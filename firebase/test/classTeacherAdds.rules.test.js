// Todd (2026-12-02): "cooking class - add recipe is teacher only". A Cooking Class is groups/{g}; its teacher is the
// group's owner (ownerUid; Make owner / Designate owner hands it on). firestore.rules now let only the teacher add a
// recipe to groups/{g}/recipes. This file replays the real writes:
//
//   * The app: test/fixtures/app-class-share-shapes-build1012.json (store build 1012, coquina-app dde97a11) and
//     app-class-share-shapes-main.json (coquina-app main = the latest over-the-air update), made by the app's own code
//     (fixtures/appClassShareShapes.gen.ts): share a new recipe, share it again (an edit), Tidy up flags, take it out,
//     put it back. Each is replayed exactly, as the teacher and as a member.
//   * The website: web/src/class_share.js classShareFields (Share recipes, Select > Add to the class),
//     recipe_page.js groupShareFields (Copy to on your own recipe) and family_box.js copiedFields (Copy to on any
//     recipe, an import to the class box), sent the way web/src/firebase.js pushFields sends them (read, stampedWrite,
//     set(merge)).
//
// Teacher: everything goes in. Member: a new recipe is refused, and so is putting back one taken out; their recipes
// shared before stay, and they can still update them, flag them and take them out. Everything else in the class
// (reading, votes) is as before, and nothing outside groups/{g}/recipes changed (families.test.js, friendGroup and
// writeShapes.rules.test.js cover the family and Friend Group boxes, untouched).
//
// Needs the Firestore emulator (skips without it):
//   firebase emulators:exec --only firestore,functions,auth,storage --project demo-coquina "npm test"
'use strict';

const { describe, it, before, after, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const { pathToFileURL } = require('node:url');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const { doc, getDoc, getDocs, collection, setDoc, deleteDoc, Timestamp, setLogLevel } = require('firebase/firestore');
const { PROJECT_ID, RULES, firestoreEmulator } = require('./helpers');

setLogLevel('silent');
const skip = firestoreEmulator() ? false : 'Firestore emulator not running (use firebase emulators:exec)';

const TEACH = 'teach';
const MEM = 'mem';
const GID = 'class1';
const G = `groups/${GID}`;

const APP = ['build1012', 'main'].map((label) => ({
  label,
  shapes: require(path.join(__dirname, 'fixtures', `app-class-share-shapes-${label}.json`)).shapes,
}));

const fill = (v, uid, rid) => {
  if (Array.isArray(v)) return v.map((x) => fill(x, uid, rid));
  if (v && typeof v === 'object') return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, fill(x, uid, rid)]));
  return typeof v === 'string' ? v.replaceAll('{uid}', uid).replaceAll('{gid}', GID).replaceAll('{rid}', rid) : v;
};

describe('Cooking Class: only the teacher adds recipes', { skip }, () => {
  let env;
  let web;
  let classShare;
  let recipePage;
  let familyBox;

  before(async () => {
    const [host, port] = firestoreEmulator().split(':');
    env = await initializeTestEnvironment({ projectId: PROJECT_ID, firestore: { rules: RULES, host, port: Number(port) } });
    const src = path.join(__dirname, '..', '..', 'web', 'src');
    const load = (f) => import(pathToFileURL(path.join(src, f)).href);
    [web, classShare, recipePage, familyBox] = await Promise.all([load('model.js'), load('class_share.js'), load('recipe_page.js'), load('family_box.js')]);
  });

  after(async () => { if (env) await env.cleanup(); });

  const db = (uid) => env.authenticatedContext(uid).firestore();
  const seed = (fn) => env.withSecurityRulesDisabled((ctx) => fn(ctx.firestore()));
  const read = async (p) => {
    let out = null;
    await seed(async (f) => { const s = await getDoc(doc(f, p)); out = s.exists() ? s.data() : null; });
    return out;
  };
  const member = (name, role = 'member') => ({ name, photoUrl: null, role, joinedAt: Timestamp.now() });

  // A member's recipe shared before the change, as the app wrote it (the main fixture's first write).
  const sharedBefore = (uid) => fill(APP[1].shapes[0].data, uid, 'old');

  // A vote wakes the functions emulator's onGroupVoteWritten, whose transaction can hold a lock for a moment: clear again.
  const clear = async () => {
    for (let i = 0; ; i++) {
      try { return await env.clearFirestore(); } catch (e) { if (i >= 5 || !/ABORTED|lock/i.test(String(e?.message))) throw e; }
      await new Promise((r) => setTimeout(r, 500));
    }
  };

  beforeEach(async () => {
    await clear();
    await seed(async (f) => {
      await setDoc(doc(f, G), {
        name: 'Supper Club', ownerUid: TEACH,
        members: { [TEACH]: member('Teach', 'owner'), [MEM]: member('Mem') }, memberUids: [TEACH, MEM],
        inviteCode: 'ABCD2345', inviteExpiresAt: Timestamp.fromMillis(Date.now() + 864e5), createdAt: Timestamp.now(),
      });
      await setDoc(doc(f, `${G}/recipes/old`), sharedBefore(MEM));
    });
  });

  const writeShape = (uid, s, rid) => setDoc(doc(db(uid), fill(s.path, uid, rid)), fill(s.data, uid, rid), { merge: true });
  const seedShape = (uid, s, rid) => seed((f) => setDoc(doc(f, fill(s.path, uid, rid)), fill(s.seed, uid, rid)));

  // ------------------------------------------------------------------ the app, write for write
  for (const { label, shapes } of APP) {
    it(`app ${label}: the teacher's writes (${shapes.length}) all go in, in order`, async () => {
      for (const s of shapes) await assertSucceeds(writeShape(TEACH, s, 'r1'), `${label}: ${s.name}`);
      assert.equal((await read(`${G}/recipes/r1`)).isDeleted, false);
    });

    it(`app ${label}: a member's new recipe is refused and nothing is written`, async () => {
      await assertFails(writeShape(MEM, shapes[0], 'r1'));
      assert.equal(await read(`${G}/recipes/r1`), null);
    });

    it(`app ${label}: a member's recipe shared before stays; they update it, flag it, take it out, not put it back`, async () => {
      for (const s of shapes.slice(1)) {
        // Each later write over the doc as it stood (its seed), shared by the member before the change.
        await seedShape(MEM, s, 'r1');
        const back = s.seed.isDeleted === true && s.data.isDeleted === false;
        if (back) await assertFails(writeShape(MEM, s, 'r1'), `${label}: ${s.name}`);
        else await assertSucceeds(writeShape(MEM, s, 'r1'), `${label}: ${s.name}`);
      }
      // Refused = untouched: still taken out, as it was.
      assert.equal((await read(`${G}/recipes/r1`)).isDeleted, true);
    });
  }

  it('existing recipes members added stay, readable by everyone in the class, with their votes', async () => {
    await seed((f) => setDoc(doc(f, `${G}/recipes/old/ratings/${TEACH}`), { stars: 5, at: 1 }));
    const old = await read(`${G}/recipes/old`);
    assert.equal(old.ownerUid, MEM);
    await assertSucceeds(getDoc(doc(db(MEM), `${G}/recipes/old`)));
    await assertSucceeds(getDoc(doc(db(TEACH), `${G}/recipes/old`)));
    await assertSucceeds(getDocs(collection(db(MEM), `${G}/recipes`)));
    await assertSucceeds(getDoc(doc(db(MEM), `${G}/recipes/old/ratings/${TEACH}`)));
    await assertFails(getDoc(doc(db('outsider'), `${G}/recipes/old`)));
  });

  it('members still vote on any recipe; the teacher still takes any one out; a member cannot put it back', async () => {
    await assertSucceeds(setDoc(doc(db(MEM), `${G}/recipes/old/ratings/${MEM}`), { stars: 4, at: Date.now() }));
    await assertSucceeds(deleteDoc(doc(db(MEM), `${G}/recipes/old/ratings/${MEM}`)));
    await assertSucceeds(setDoc(doc(db(TEACH), `${G}/recipes/old`), { isDeleted: true, _ts: { isDeleted: Date.now() } }, { merge: true }));
    await assertFails(setDoc(doc(db(MEM), `${G}/recipes/old`), { isDeleted: false, _ts: { isDeleted: Date.now() + 1 } }, { merge: true }));
    // The teacher can't edit a member's recipe (only take it out), as before.
    await assertFails(setDoc(doc(db(TEACH), `${G}/recipes/old`), { title: 'Mine now' }, { merge: true }));
  });

  it('a member deletes their own old recipe outright, as before; nobody else\'s', async () => {
    await seed((f) => setDoc(doc(f, `${G}/recipes/t1`), { title: 'Bread', ownerUid: TEACH, sharedAt: 1 }));
    await assertFails(deleteDoc(doc(db(MEM), `${G}/recipes/t1`)));
    await assertSucceeds(deleteDoc(doc(db(MEM), `${G}/recipes/old`)));
  });

  it('a new teacher (Make owner) adds; the old teacher, now a member, does not, and keeps updating their own', async () => {
    await seed(async (f) => {
      await setDoc(doc(f, G), {
        ownerUid: MEM, members: { [TEACH]: member('Teach'), [MEM]: member('Mem', 'owner') }, memberUids: [TEACH, MEM],
      }, { merge: true });
      await setDoc(doc(f, `${G}/recipes/t1`), fill(APP[1].shapes[0].data, TEACH, 't1'));
    });
    await assertSucceeds(writeShape(MEM, APP[1].shapes[0], 'r9'));
    await assertFails(writeShape(TEACH, APP[1].shapes[0], 'r8'));
    await assertSucceeds(setDoc(doc(db(TEACH), `${G}/recipes/t1`), { title: 'Better bread', _ts: { title: Date.now() } }, { merge: true }));
  });

  it('nobody outside the class adds, and nobody adds under someone else\'s name', async () => {
    await assertFails(writeShape('outsider', APP[1].shapes[0], 'r1'));
    await assertFails(setDoc(doc(db(TEACH), `${G}/recipes/x`), fill(APP[1].shapes[0].data, MEM, 'x')));
  });

  // ------------------------------------------------------------------ the website (web/src/firebase.js pushFields)
  async function webPush(uid, rid, fields) {
    const p = `${G}/recipes/${rid}`;
    const w = web.stampedWrite(await read(p), fields, Date.now());
    return setDoc(doc(db(uid), p), w, { merge: true });
  }
  const mine = (id) => ({ ...web.newRecipeFields({ title: 'Tomato soup', ingredients: [{ raw: '2 tomatoes' }], steps: [{ text: 'Simmer.' }] }, Date.now()), id });
  const who = (uid) => ({ ownerUid: uid, ownerName: uid, now: Date.now() });
  const webShapes = () => [
    ['Share recipes / Select > Add to the class (class_share.js classShareFields)', 'w1', (uid) => classShare.classShareFields(mine('w1'), who(uid))],
    ['Copy to on your own recipe (recipe_page.js groupShareFields)', 'w2', (uid) => recipePage.groupShareFields(mine('w2'), who(uid))],
    ['Copy to on any recipe, an import into the class box (copy_to.js copyToGroup)', 'w3', (uid) => {
      const f = familyBox.copiedFields(mine('w3'), Date.now(), {});
      delete f.photoRef;
      return { ...f, ownerUid: uid, ownerName: uid, sharedAt: Date.now() };
    }],
  ];

  it('website: the teacher\'s shares and copies go in, and updates to them', async () => {
    for (const [name, rid, fields] of webShapes()) {
      await assertSucceeds(webPush(TEACH, rid, fields(TEACH)), `web teacher: ${name}`);
      await assertSucceeds(webPush(TEACH, rid, { title: 'Better soup' }), `web teacher edit: ${name}`);
    }
  });

  it('website: a member\'s shares and copies are refused, and nothing is written', async () => {
    for (const [name, rid, fields] of webShapes()) {
      await assertFails(webPush(MEM, rid, fields(MEM)), `web member: ${name}`);
      assert.equal(await read(`${G}/recipes/${rid}`), null);
    }
  });

  it('website: a member updates and takes out their own recipe shared before', async () => {
    await assertSucceeds(webPush(MEM, 'old', recipePage.groupShareFields(mine('old'), who(MEM))));
    await assertSucceeds(webPush(MEM, 'old', { isDeleted: true }));
    await assertFails(webPush(MEM, 'old', recipePage.groupShareFields(mine('old'), who(MEM))));
  });
});
