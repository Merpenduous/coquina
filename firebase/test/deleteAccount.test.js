// deleteAccount callable against the Firestore + Functions + Auth emulators (skips without them):
//   firebase emulators:exec --only firestore,functions,auth --project demo-coquina "npm test"
'use strict';

const { describe, it, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { initializeTestEnvironment } = require('@firebase/rules-unit-testing');
const { doc, setDoc, getDoc, collection, getDocs, Timestamp, setLogLevel } = require('firebase/firestore');

setLogLevel('silent');
const {
  PROJECT_ID, RULES, firestoreEmulator, storageEmulator, authEmulator, callCallable, createAuthUser, authUserExists,
} = require('./helpers');
const quota = require('../functions/lib/quota');
const { deleteUserPhotos, deletePhotosAndUser, voteUndo } = require('../functions/lib/deleteAccount');
// The same firebase-admin the function uses (functions/node_modules), so isEqual compares like with like.
const { FieldValue } = require(require.resolve('firebase-admin/firestore', { paths: [require('node:path').join(__dirname, '..', 'functions')] }));

/** The bucket the functions emulator names for this project (FIREBASE_CONFIG). */
const BUCKET = 'gs://demo-coquina.appspot.com';

const skip = firestoreEmulator() && authEmulator() ? false
  : 'Firestore/Functions/Auth emulators not running (use firebase emulators:exec --only firestore,functions,auth)';

describe('voteUndo (up/down idea votes, 2026-11-27)', () => {
  const same = (got, want) => {
    assert.deepEqual(Object.keys(got).sort(), Object.keys(want).sort());
    for (const k of Object.keys(want)) assert.ok(got[k].isEqual(want[k]), k);
  };
  it('an up vote takes back up, score and votes', () => {
    same(voteUndo(1), { up: FieldValue.increment(-1), score: FieldValue.increment(-1), votes: FieldValue.increment(-1) });
  });
  it('a down vote takes back down, gives the score back, and votes', () => {
    same(voteUndo(-1), { down: FieldValue.increment(-1), score: FieldValue.increment(1), votes: FieldValue.increment(-1) });
  });
  it('an old vote without a value ({at} only) was an up vote', () => {
    same(voteUndo(undefined), voteUndo(1));
    same(voteUndo(null), voteUndo(1));
  });
});

describe('deleteUserPhotos', () => {
  const fakeBucket = (names, { page = 2, fail } = {}) => {
    const left = new Set(names);
    return {
      left,
      async getFiles(q) {
        if (fail) throw fail;
        const all = [...left].filter((n) => n.startsWith(q.prefix));
        const files = all.slice(0, page).map((n) => ({ delete: async () => { left.delete(n); } }));
        return [files, all.length > page ? { ...q, pageToken: 't' } : null];
      },
    };
  };

  it('deletes only that person’s folder, over several pages, and is idempotent', async () => {
    const b = fakeBucket(['users/a/recipes/1/x.jpg', 'users/a/recipes/2/x.jpg', 'users/a/cooks/3/x.jpg', 'users/ab/recipes/1/x.jpg']);
    assert.equal(await deleteUserPhotos(b, 'a'), 3);
    assert.deepEqual([...b.left], ['users/ab/recipes/1/x.jpg']);
    assert.equal(await deleteUserPhotos(b, 'a'), 0);
  });
  it('no bucket, or one that does not exist, is nothing to delete', async () => {
    assert.equal(await deleteUserPhotos(null, 'a'), 0);
    assert.equal(await deleteUserPhotos(fakeBucket([], { fail: Object.assign(new Error('no bucket'), { code: 404 }) }), 'a'), 0);
  });
  it('an object already gone is fine; any other failure is not swallowed', async () => {
    const gone = { getFiles: async () => [[{ delete: async () => { throw Object.assign(new Error('x'), { code: 404 }); } }], null] };
    assert.equal(await deleteUserPhotos(gone, 'a'), 0);
    const refused = Object.assign(new Error('refused'), { code: 403 });
    await assert.rejects(deleteUserPhotos(fakeBucket([], { fail: refused }), 'a'), /refused/);
    await assert.rejects(deleteUserPhotos({ getFiles: async () => [[{ delete: async () => { throw refused; } }], null] }, 'a'), /refused/);
  });
  it('a photo another phone uploads while the account is being deleted goes too; a failed second look is not a failure', async () => {
    const b = fakeBucket(['users/a/recipes/1/x.jpg']);
    const auth = { deleteUser: async () => { b.left.add('users/a/recipes/late/x.jpg'); } };
    assert.equal(await deletePhotosAndUser(b, auth, 'a'), 2);
    assert.deepEqual([...b.left], []);
    const broken = fakeBucket([]);
    const later = { deleteUser: async () => { broken.getFiles = async () => { throw new Error('down'); }; } };
    assert.equal(await deletePhotosAndUser(broken, later, 'a'), 0);
    // Before the account is gone a failure still stops everything: it can be retried.
    let deleted = false;
    await assert.rejects(deletePhotosAndUser({ getFiles: async () => { throw new Error('down'); } }, { deleteUser: async () => { deleted = true; } }, 'a'));
    assert.equal(deleted, false);
  });
  it('a uid that is not one path segment is refused before anything is listed', async () => {
    for (const bad of ['', null, undefined, 'a/b', '..', 'a b']) await assert.rejects(deleteUserPhotos(fakeBucket([]), bad), /uid/);
  });
});

describe('callable deleteAccount: photos', { skip: skip || (storageEmulator() ? false : 'Storage emulator not running') }, () => {
  it('removes the caller’s Storage objects and nobody else’s; a second run still succeeds', async () => {
    const { ref, uploadBytes, getBytes } = require('firebase/storage');
    const [host, port] = storageEmulator().split(':');
    const env = await initializeTestEnvironment({
      projectId: PROJECT_ID,
      storage: { rules: require('node:fs').readFileSync(require('node:path').join(__dirname, '..', 'storage.rules'), 'utf8'), host, port: Number(port) },
    });
    try {
      const me = await createAuthUser(`photos-${Date.now().toString(36)}@example.com`);
      const h = 'a'.repeat(32);
      const mine = [`users/${me.uid}/recipes/r1/${h}.jpg`, `users/${me.uid}/cooks/c1/${h}.jpg`];
      const other = `users/${me.uid}x/recipes/r1/${h}.jpg`;
      const run = (fn) => env.withSecurityRulesDisabled((c) => fn(c.storage(BUCKET)));
      await run(async (s) => { for (const p of [...mine, other]) await uploadBytes(ref(s, p), new Uint8Array(10), { contentType: 'image/jpeg' }); });
      const r = await callCallable('deleteAccount', null, me);
      assert.equal(r.body.result?.ok, true, JSON.stringify(r.body));
      assert.equal(r.body.result.deleted.photos, 2);
      await run(async (s) => {
        for (const p of mine) await assert.rejects(getBytes(ref(s, p)), (e) => e.code === 'storage/object-not-found');
        assert.equal((await getBytes(ref(s, other))).byteLength, 10);
      });
      const again = await callCallable('deleteAccount', null, { uid: me.uid });
      assert.equal(again.body.result?.deleted.photos, 0, JSON.stringify(again.body));
    } finally {
      await env.cleanup();
    }
  });
});

describe('callable deleteAccount', { skip }, () => {
  let env;
  before(async () => {
    const [host, port] = firestoreEmulator().split(':');
    env = await initializeTestEnvironment({ projectId: PROJECT_ID, firestore: { rules: RULES, host, port: Number(port) } });
  });
  after(async () => { if (env) await env.cleanup(); });

  const seed = (fn) => env.withSecurityRulesDisabled((ctx) => fn(ctx.firestore()));
  const data = async (path) => {
    let d = null;
    await seed(async (f) => { const s = await getDoc(doc(f, path)); d = s.exists() ? s.data() : null; });
    return d;
  };
  const exists = async (path) => (await data(path)) !== null;
  const count = async (path) => {
    let c = 0;
    await seed(async (f) => { c = (await getDocs(collection(f, path))).size; });
    return c;
  };

  it('requires sign-in', async () => {
    const r = await callCallable('deleteAccount', null, null);
    assert.equal(r.body.error?.status, 'UNAUTHENTICATED');
  });

  it("removes everything of the caller's, keeps everyone else's, and is idempotent", async () => {
    const tag = Date.now().toString(36);
    const me = await createAuthUser(`leaver-${tag}@example.com`);
    const other = await createAuthUser(`stayer-${tag}@example.com`);
    const m = quota.monthKey(new Date());
    const G = `groups/g-${tag}`; // shared with other
    const SOLO = `groups/solo-${tag}`; // only me: deleted with me
    const T_MINE = `${G}/mealTrains/mine-${tag}`; // I organize
    const T_THEIRS = `${G}/mealTrains/theirs-${tag}`; // other organizes, I claimed a day

    await seed(async (f) => {
      await setDoc(doc(f, `users/${me.uid}`), { name: 'Leaver' });
      await setDoc(doc(f, `users/${me.uid}/recipes/r1`), { title: 'Soup' });
      await setDoc(doc(f, `users/${me.uid}/pantry/p1`), { name: 'Salt' });
      await setDoc(doc(f, `users/${me.uid}/entitlements/play`), { active: true });
      await setDoc(doc(f, `usage/${me.uid}_${m}`), { count: 4, uid: me.uid });
      await setDoc(doc(f, `usage/${me.uid}_2026-01`), { count: 9, uid: me.uid });
      await setDoc(doc(f, `users/${other.uid}/recipes/r1`), { title: 'Their soup' });
      await setDoc(doc(f, `usage/${other.uid}_${m}`), { count: 2, uid: other.uid });

      await setDoc(doc(f, G), { name: 'Supper Club', members: { [me.uid]: true, [other.uid]: true } });
      await setDoc(doc(f, SOLO), { name: 'Just me', members: { [me.uid]: true } });
      await setDoc(doc(f, `${SOLO}/recipes/x`), { title: 'Solo pie', ownerUid: me.uid });
      await setDoc(doc(f, `${G}/recipes/mine`), { title: 'My pie', ownerUid: me.uid });
      await setDoc(doc(f, `${G}/recipes/theirs`), { title: 'Their pie', ownerUid: other.uid });

      await setDoc(doc(f, T_MINE), { organizerUid: me.uid, recipientName: 'The Smiths' });
      await setDoc(doc(f, `${T_MINE}/private/details`), { address: '1 Elm St' });
      await setDoc(doc(f, `${T_MINE}/slots/1`), { epochDay: 1, volunteerUid: other.uid });
      await setDoc(doc(f, `publicSummaries/tok-${tag}`), { organizerUid: me.uid, groupId: 'g', trainId: 'mine' });

      await setDoc(doc(f, T_THEIRS), { organizerUid: other.uid, recipientName: 'The Jones' });
      await setDoc(doc(f, `${T_THEIRS}/private/details`), { address: '2 Oak St' });
      await setDoc(doc(f, `${T_THEIRS}/slots/5`), { epochDay: 5, volunteerUid: me.uid, volunteerName: 'Leaver', dishTitle: 'Ziti' });
      await setDoc(doc(f, `${T_THEIRS}/slots/6`), { epochDay: 6, volunteerUid: other.uid, dishTitle: 'Chili' });
      await setDoc(doc(f, `${T_THEIRS}/claims/${me.uid}`), { slotId: '5' });
      await setDoc(doc(f, `${T_THEIRS}/claims/${other.uid}`), { slotId: '6' });
      await setDoc(doc(f, `publicSummaries/tok-other-${tag}`), { organizerUid: other.uid, groupId: 'g', trainId: 'theirs' });
    });

    const r = await callCallable('deleteAccount', null, me);
    assert.equal(r.body.result?.ok, true, JSON.stringify(r.body));

    // mine: gone
    assert.equal(await exists(`users/${me.uid}`), false);
    assert.equal(await count(`users/${me.uid}/recipes`), 0);
    assert.equal(await count(`users/${me.uid}/pantry`), 0);
    assert.equal(await exists(`users/${me.uid}/entitlements/play`), false);
    assert.equal(await exists(`usage/${me.uid}_${m}`), false);
    assert.equal(await exists(`usage/${me.uid}_2026-01`), false);
    assert.equal(await exists(`${G}/recipes/mine`), false);
    assert.equal(await exists(SOLO), false);
    assert.equal(await exists(`${SOLO}/recipes/x`), false);
    assert.equal(await exists(T_MINE), false);
    assert.equal(await exists(`${T_MINE}/private/details`), false);
    assert.equal(await exists(`${T_MINE}/slots/1`), false);
    assert.equal(await exists(`publicSummaries/tok-${tag}`), false);
    assert.equal(await exists(`${T_THEIRS}/claims/${me.uid}`), false);
    const released = await data(`${T_THEIRS}/slots/5`);
    assert.equal(released.volunteerUid, null);
    assert.equal(released.volunteerName, null);
    assert.equal(released.epochDay, 5, 'the day itself stays, open for someone else');
    assert.deepEqual((await data(G)).members, { [other.uid]: true });
    assert.equal(await authUserExists(me.uid), false, 'auth user deleted');

    // everyone else's: untouched
    assert.equal((await data(`users/${other.uid}/recipes/r1`)).title, 'Their soup');
    assert.equal((await data(`usage/${other.uid}_${m}`)).count, 2);
    assert.equal(await exists(`${G}/recipes/theirs`), true);
    assert.equal(await exists(T_THEIRS), true);
    assert.equal((await data(`${T_THEIRS}/private/details`)).address, '2 Oak St');
    assert.equal((await data(`${T_THEIRS}/slots/6`)).volunteerUid, other.uid);
    assert.equal(await exists(`${T_THEIRS}/claims/${other.uid}`), true);
    assert.equal(await exists(`publicSummaries/tok-other-${tag}`), true);
    assert.equal(await authUserExists(other.uid), true);

    // idempotent: a second run (unsigned token for the same uid; the Auth user is already gone) still succeeds
    const again = await callCallable('deleteAccount', null, { uid: me.uid });
    assert.equal(again.body.result?.ok, true, JSON.stringify(again.body));
    const d = again.body.result.deleted;
    assert.equal(d.groupsLeft + d.groupsDeleted + d.trains + d.usage + d.userDocs + d.slotsReleased, 0);
  });

  it('real groups (memberUids + member objects): leaves them, hands ownership on, deletes a group left empty', async () => {
    const tag = `real-${Date.now().toString(36)}`;
    const owner = await createAuthUser(`owner-${tag}@example.com`);
    const first = await createAuthUser(`first-${tag}@example.com`);
    const later = await createAuthUser(`later-${tag}@example.com`);
    const G = `groups/g-${tag}`;
    const ALONE = `groups/alone-${tag}`;
    const member = (role, joinedAt) => ({ name: role, photoUrl: null, role, joinedAt });
    await seed(async (f) => {
      await setDoc(doc(f, G), {
        name: 'Family', ownerUid: owner.uid, inviteCode: 'ABCDEFGH', inviteExpiresAt: 0, createdAt: 1,
        members: { [owner.uid]: member('owner', 1), [later.uid]: member('member', 30), [first.uid]: member('member', 20) },
        memberUids: [owner.uid, later.uid, first.uid],
      });
      await setDoc(doc(f, ALONE), {
        name: 'Solo', ownerUid: owner.uid, inviteCode: 'HGFEDCBA', inviteExpiresAt: 0, createdAt: 1,
        members: { [owner.uid]: member('owner', 1) }, memberUids: [owner.uid],
      });
      await setDoc(doc(f, `${G}/recipes/mine`), { title: 'Pie', ownerUid: owner.uid });
    });

    const r = await callCallable('deleteAccount', null, owner);
    assert.equal(r.body.result?.ok, true, JSON.stringify(r.body));
    const g = await data(G);
    // the owner's code dies with them; the heir owns a fresh one
    assert.notEqual(g.inviteCode, 'ABCDEFGH');
    assert.match(g.inviteCode, /^[A-HJKMNP-Z2-9]{8}$/);
    const inv = await data(`invites/${g.inviteCode}`);
    assert.equal(inv.groupId, `g-${tag}`);
    assert.equal(inv.createdBy, first.uid);
    assert.ok(inv.expiresAt.toMillis() > Date.now());
    assert.deepEqual(g.memberUids.slice().sort(), [first.uid, later.uid].sort());
    assert.equal(g.members[owner.uid], undefined);
    assert.equal(g.ownerUid, first.uid, 'the longest-standing member becomes owner');
    assert.equal(g.members[first.uid].role, 'owner');
    assert.equal(g.members[later.uid].role, 'member');
    assert.equal(await exists(`${G}/recipes/mine`), false);
    assert.equal(await exists(ALONE), false);
    assert.equal(r.body.result.deleted.ownershipPassed, 1);
  });

  it('current group shape with Timestamp joinedAt (what joinGroup writes): heir = earliest; invites cleaned up', async () => {
    const tag = `ts-${Date.now().toString(36)}`;
    const owner = await createAuthUser(`owner-${tag}@example.com`);
    const early = await createAuthUser(`early-${tag}@example.com`);
    const late = await createAuthUser(`late-${tag}@example.com`);
    const G = `groups/g-${tag}`;
    const LAST = `groups/last-${tag}`;
    const at = (ms) => Timestamp.fromMillis(ms);
    const member = (role, joinedAt) => ({ name: role, photoUrl: null, role, joinedAt });
    const codeA = 'KMNP2345';
    const codeB = 'KMNP2346';
    const codeOld = 'KMNP2347';
    await seed(async (f) => {
      // late's uid may sort before early's: only joinedAt decides
      await setDoc(doc(f, G), {
        name: 'Family', ownerUid: owner.uid, inviteCode: codeA, inviteExpiresAt: at(Date.now() + 1e9), createdAt: at(1),
        members: { [owner.uid]: member('owner', at(1_700_000_000_000)), [late.uid]: member('member', at(1_700_000_900_000)),
          [early.uid]: member('member', at(1_700_000_000_500)) },
        memberUids: [owner.uid, late.uid, early.uid],
      });
      await setDoc(doc(f, `invites/${codeA}`), { groupId: `g-${tag}`, createdBy: owner.uid, expiresAt: at(Date.now() + 1e9) });
      await setDoc(doc(f, `invites/${codeOld}`), { groupId: `g-${tag}`, createdBy: owner.uid, expiresAt: at(Date.now() + 1e9) });
      // owner is the last member here: the group and its invite go
      await setDoc(doc(f, LAST), {
        name: 'Solo', ownerUid: owner.uid, inviteCode: codeB, inviteExpiresAt: at(Date.now() + 1e9), createdAt: at(1),
        members: { [owner.uid]: member('owner', at(1)) }, memberUids: [owner.uid],
      });
      await setDoc(doc(f, `invites/${codeB}`), { groupId: `last-${tag}`, createdBy: owner.uid, expiresAt: at(Date.now() + 1e9) });
    });

    const r = await callCallable('deleteAccount', null, owner);
    assert.equal(r.body.result?.ok, true, JSON.stringify(r.body));
    const g = await data(G);
    assert.equal(g.ownerUid, early.uid, 'earliest joinedAt (a Timestamp) inherits');
    assert.equal(g.members[early.uid].role, 'owner');
    assert.deepEqual(g.memberUids.slice().sort(), [early.uid, late.uid].sort());
    assert.equal(await exists(`invites/${codeA}`), false, "the leaver's live code is gone");
    assert.equal(await exists(`invites/${codeOld}`), false, 'their older codes too');
    assert.equal((await data(`invites/${g.inviteCode}`)).createdBy, early.uid);
    assert.equal(await exists(LAST), false, 'last member leaving deletes the group');
    assert.equal(await exists(`invites/${codeB}`), false, "and the deleted group's invite");
    // the heir can now rotate the code with the normal client batch (rules: current owner may delete)
    const { assertSucceeds } = require('@firebase/rules-unit-testing');
    const { writeBatch } = require('firebase/firestore');
    const h = env.authenticatedContext(early.uid).firestore();
    const b = writeBatch(h);
    b.update(doc(h, G), { inviteCode: 'QRST6789', inviteExpiresAt: at(Date.now() + 86400000) });
    b.delete(doc(h, `invites/${g.inviteCode}`));
    b.set(doc(h, 'invites/QRST6789'), { groupId: `g-${tag}`, createdBy: early.uid, expiresAt: at(Date.now() + 86400000) });
    await assertSucceeds(b.commit());
  });

  it('Cook Together: deletes sessions the leaver hosted (with all progress) and their own progress elsewhere', async () => {
    const tag = `ct-${Date.now().toString(36)}`;
    const host = await createAuthUser(`host-${tag}@example.com`);
    const cook = await createAuthUser(`cook-${tag}@example.com`);
    const G = `groups/g-${tag}`; // host owns, cook is in
    const H = `groups/h-${tag}`; // cook owns, host is in
    const member = (role, joinedAt) => ({ name: role, photoUrl: null, role, joinedAt });
    const recipe = { title: 'Soup', servings: 2, ingredients: ['1 onion'], steps: ['Chop'] };
    const session = (hostUid) => ({ recipeId: 'r1', recipe, hostUid, hostName: 'X', startedAt: Timestamp.now(),
      endsAt: Timestamp.fromMillis(Date.now() + 3600000), status: 'open' });
    const progress = (name) => ({ name, step: 0, totalSteps: 1, done: false, updatedAt: Timestamp.now() });
    await seed(async (f) => {
      await setDoc(doc(f, G), { name: 'A', ownerUid: host.uid, inviteCode: 'ABCDEFGJ', inviteExpiresAt: 0, createdAt: 1,
        members: { [host.uid]: member('owner', 1), [cook.uid]: member('member', 2) }, memberUids: [host.uid, cook.uid] });
      await setDoc(doc(f, H), { name: 'B', ownerUid: cook.uid, inviteCode: 'ABCDEFGK', inviteExpiresAt: 0, createdAt: 1,
        members: { [cook.uid]: member('owner', 1), [host.uid]: member('member', 2) }, memberUids: [cook.uid, host.uid] });
      await setDoc(doc(f, `${G}/cookSessions/s1`), session(host.uid));
      await setDoc(doc(f, `${G}/cookSessions/s1/progress/${cook.uid}`), progress('Cook'));
      await setDoc(doc(f, `${H}/cookSessions/s2`), session(cook.uid));
      await setDoc(doc(f, `${H}/cookSessions/s2/progress/${host.uid}`), progress('Host'));
      await setDoc(doc(f, `${H}/cookSessions/s2/progress/${cook.uid}`), progress('Cook'));
    });

    const r = await callCallable('deleteAccount', null, host);
    assert.equal(r.body.result?.ok, true, JSON.stringify(r.body));
    assert.equal(await exists(`${G}/cookSessions/s1`), false, 'the session they hosted goes');
    assert.equal(await exists(`${G}/cookSessions/s1/progress/${cook.uid}`), false, 'with every progress doc under it');
    assert.equal(await exists(`${H}/cookSessions/s2/progress/${host.uid}`), false, 'their progress elsewhere goes');
    assert.equal(await exists(`${H}/cookSessions/s2`), true, "someone else's session stays");
    assert.equal(await exists(`${H}/cookSessions/s2/progress/${cook.uid}`), true, "and the other cook's progress");
    assert.equal(r.body.result.deleted.cookSessions, 1);
    assert.equal(r.body.result.deleted.cookProgress, 1);
  });

  it('keeps the hashed per-person AI counter, so delete + sign in again does not reset the month', async () => {
    const tag = `q-${Date.now().toString(36)}`;
    const email = `again-${tag}@example.com`;
    const first = await createAuthUser(email);
    const m = quota.monthKey(new Date());
    const idDoc = `usage/${quota.identityUsageId(quota.identityKey({ email, email_verified: true }), new Date())}`;
    // Auth-emulator email/password users are unverified; the callable sees what the token says, so use an
    // unsigned verified-email token for the same uid (as a Google sign-in would be).
    const signedIn = { uid: first.uid, email, emailVerified: true };
    // 1.0.13: only the family allowlist keeps monthly counters (everyone else spends bought actions).
    await seed((f) => setDoc(doc(f, 'config/familyAllowlist'), { emails: [email], uids: [] }));
    const used = await callCallable('aiRequest', { kind: 'learnformat', payload: '{}' }, signedIn);
    assert.equal(used.body.result?.ok, true, JSON.stringify(used.body));
    assert.equal((await data(idDoc)).count, 1);
    const del = await callCallable('deleteAccount', null, signedIn);
    assert.equal(del.body.result?.ok, true, JSON.stringify(del.body));
    assert.equal(await exists(`usage/${first.uid}_${m}`), false, 'the uid counter goes');
    const kept = await data(idDoc);
    assert.equal(kept.count, 1, 'the identity counter stays');
    assert.equal(kept.uid, undefined, 'and names nobody');
    assert.equal(kept.email, undefined);
    // same person, new uid
    const again = { uid: `new-${tag}`, email: email.toUpperCase(), emailVerified: true };
    const q = (await callCallable('getQuota', null, again)).body.result;
    assert.equal(q.used, 1, JSON.stringify(q));
  });

  it('1.0.13: ideas, votes, feedback, reports, blocks, the ledger, consent go; formats and purchases lose the uid', async () => {
    const tag = `s-${Date.now().toString(36)}`;
    const email = `social-${tag}@example.com`;
    const me = await createAuthUser(email);
    const other = await createAuthUser(`other-${tag}@example.com`);
    const signedIn = { uid: me.uid, email, emailVerified: true };
    const mine = `ideas/mine-${tag}`;
    const theirs = `ideas/theirs-${tag}`;
    const upIdea = `ideas/up-${tag}`;
    const downIdea = `ideas/down-${tag}`;
    await seed(async (f) => {
      await setDoc(doc(f, `users/${me.uid}`), { aiConsentVersion: 1, termsVersion: 1 });
      await setDoc(doc(f, `users/${me.uid}/blocked/${other.uid}`), { name: 'Other' });
      await setDoc(doc(f, `users/${me.uid}/entitlements/actions`), { balance: 40 });
      await setDoc(doc(f, mine), { title: 'Mine', uid: me.uid, votes: 2, hidden: false });
      await setDoc(doc(f, `${mine}/votes/${other.uid}`), { at: 1 });
      await setDoc(doc(f, theirs), { title: 'Theirs', uid: other.uid, votes: 2, hidden: false });
      await setDoc(doc(f, `${theirs}/votes/${me.uid}`), { at: 1 }); // legacy vote: no value = up
      await setDoc(doc(f, `${theirs}/votes/${other.uid}`), { at: 1 });
      await setDoc(doc(f, upIdea), { title: 'Up', uid: other.uid, votes: 3, up: 3, down: 0, score: 3, hidden: false });
      await setDoc(doc(f, `${upIdea}/votes/${me.uid}`), { value: 1, at: 1 });
      await setDoc(doc(f, downIdea), { title: 'Down', uid: other.uid, votes: 2, up: 1, down: 1, score: 0, hidden: false });
      await setDoc(doc(f, `${downIdea}/votes/${me.uid}`), { value: -1, at: 1 });
      await setDoc(doc(f, `ideaPosts/${me.uid}`), { last: 1 });
      await setDoc(doc(f, `feedback/fb1-${tag}`), { uid: me.uid, email, message: 'a' });
      await setDoc(doc(f, `feedback/fb2-${tag}`), { uid: null, email, message: 'signed-in-before' });
      await setDoc(doc(f, `feedback/fb3-${tag}`), { uid: other.uid, email: 'x@example.com', message: 'theirs' });
      await setDoc(doc(f, `reports/r1-${tag}`), { reporterUid: me.uid, targetOwnerUid: other.uid });
      await setDoc(doc(f, `reports/r2-${tag}`), { reporterUid: other.uid, targetOwnerUid: me.uid, targetPath: mine });
      await setDoc(doc(f, `importFormats/f-${tag}`), { name: 'Fmt', createdBy: me.uid });
      await setDoc(doc(f, `purchases/PLAY_STORE_${tag}`), { uid: me.uid, actions: 75, refunded: false });
    });
    const del = await callCallable('deleteAccount', null, signedIn);
    assert.equal(del.body.result?.ok, true, JSON.stringify(del.body));
    const d = del.body.result.deleted;
    assert.deepEqual({ ideas: d.ideas, ideaVotes: d.ideaVotes, feedback: d.feedback, reports: d.reports,
      reportsAbout: d.reportsAbout, formats: d.formats, purchases: d.purchases },
    { ideas: 1, ideaVotes: 3, feedback: 2, reports: 1, reportsAbout: 1, formats: 1, purchases: 1 });
    assert.equal(await exists(mine), false);
    assert.equal(await exists(`${mine}/votes/${other.uid}`), false, 'votes on their idea go with it');
    assert.equal((await data(theirs)).votes, 1, 'their vote on another idea is taken off the count');
    const legacy = await data(theirs);
    assert.deepEqual({ up: legacy.up, score: legacy.score }, { up: -1, score: -1 }, 'a legacy vote counts as up (fields created)');
    const up = await data(upIdea);
    assert.deepEqual({ votes: up.votes, up: up.up, down: up.down, score: up.score }, { votes: 2, up: 2, down: 0, score: 2 });
    const down = await data(downIdea);
    assert.deepEqual({ votes: down.votes, up: down.up, down: down.down, score: down.score }, { votes: 1, up: 1, down: 0, score: 1 });
    assert.equal(await exists(`${upIdea}/votes/${me.uid}`), false);
    assert.equal(await exists(`${downIdea}/votes/${me.uid}`), false);
    assert.equal(await exists(`${theirs}/votes/${me.uid}`), false);
    assert.equal(await exists(`${theirs}/votes/${other.uid}`), true);
    assert.equal(await exists(`ideaPosts/${me.uid}`), false);
    assert.equal(await exists(`feedback/fb1-${tag}`), false);
    assert.equal(await exists(`feedback/fb2-${tag}`), false, 'by verified email too');
    assert.equal(await exists(`feedback/fb3-${tag}`), true);
    assert.equal(await exists(`reports/r1-${tag}`), false);
    assert.equal((await data(`reports/r2-${tag}`)).targetOwnerUid, null, 'kept for moderation, without their uid');
    assert.equal((await data(`importFormats/f-${tag}`)).createdBy, undefined);
    assert.equal((await data(`importFormats/f-${tag}`)).name, 'Fmt');
    const p = await data(`purchases/PLAY_STORE_${tag}`);
    assert.deepEqual({ uid: p.uid, actions: p.actions }, { uid: null, actions: 75 });
    assert.equal(await exists(`users/${me.uid}`), false, 'consent and terms answers go with the user doc');
    assert.equal(await exists(`users/${me.uid}/blocked/${other.uid}`), false);
    assert.equal(await exists(`users/${me.uid}/entitlements/actions`), false);
    // idempotent
    const again = await callCallable('deleteAccount', null, signedIn);
    assert.equal(again.body.result?.ok, true, JSON.stringify(again.body));
  });
});
