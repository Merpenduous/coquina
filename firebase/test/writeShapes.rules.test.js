// SR-1 / SY-2 (Todd 2026-12-02, "build all your recommendations"): firestore.rules now checks the shape of every
// client-writable sync document and requires `_m` == the server's time on the delta-synced collections. This file
// proves the tightening still accepts everything the app and the website write, and refuses the rest.
//
//   * The app: test/fixtures/app-write-shapes-build1012.json (store build 1012, coquina-app dde97a11) and
//     app-write-shapes-main.json (coquina-app main = the latest over-the-air update), made by the app's own code
//     (fixtures/appWriteShapes.gen.ts says how to re-make them). Each is replayed exactly, sentinels included.
//   * The website: built here with web/src/model.js and web/src/fileimport_map.js (pure modules) the way
//     web/src/firebase.js pushFields / shareRecipe / saveAdvanced / saveStores / saveSharedMarks send them.
//   * Tombstones: the minimal tombstone another change is moving deletes to ({isDeleted, _ts, _m}, content fields
//     removed), both as a replacing set and as an update with deleteField().
//   * Negative cases: other collections, deeper paths, unknown keys, wrong types, sizes, `_m` missing or not now,
//     server-only fields (entitlements, tester marks), another member's name on a wish or a snapshot.
//
// Needs the Firestore emulator (skips without it):
//   firebase emulators:exec --only firestore,functions,auth,storage --project demo-coquina "npm test"
'use strict';

const { describe, it, before, after, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const { pathToFileURL } = require('node:url');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const {
  doc, getDoc, setDoc, updateDoc, deleteDoc, serverTimestamp, deleteField, Timestamp, setLogLevel,
} = require('firebase/firestore');
const { PROJECT_ID, RULES, firestoreEmulator } = require('./helpers');

setLogLevel('silent');
const skip = firestoreEmulator() ? false : 'Firestore emulator not running (use firebase emulators:exec)';

const ME = 'alice';
const OTHER = 'bob';
const FID = 'fam1';
const today = () => new Date().toISOString().slice(0, 10);
let autoN = 0;
const fill = (p) => p.replaceAll('{uid}', ME).replaceAll('{fid}', FID).replaceAll('{other}', OTHER).replaceAll('{today}', today())
  .replaceAll('{auto}', () => `auto${++autoN}`);

/** Fixture JSON -> SDK values: {$serverTimestamp} / {$deleteField} sentinels, placeholders in strings. */
function revive(v, { forSeed = false } = {}) {
  if (Array.isArray(v)) return v.map((x) => revive(x, { forSeed }));
  if (v && typeof v === 'object') {
    if (v.$serverTimestamp === true) return forSeed ? Timestamp.fromMillis(Date.now() - 60_000) : serverTimestamp();
    if (v.$deleteField === true) return deleteField();
    return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, revive(x, { forSeed })]));
  }
  return typeof v === 'string' ? fill(v) : v;
}

function write(db, shape) {
  const ref = doc(db, fill(shape.path));
  const data = revive(shape.data);
  if (shape.op === 'update') return updateDoc(ref, data);
  return setDoc(ref, data, shape.op === 'setMerge' ? { merge: true } : {});
}

const APP_FIXTURES = ['build1012', 'main'].map((label) => ({
  label,
  shapes: require(path.join(__dirname, 'fixtures', `app-write-shapes-${label}.json`)).shapes,
}));

/** A new list line as the website writes it. Since coquina #130 the website's grocery list runs the app's core
 * (web/src/grocery_core.js itemFields = core groceryItemToJson, encodeDefaults, plus sortOrder), which plain node can't
 * load here; this is that shape, and the app fixtures replay the core's own output. */
function groceryFields({ name, sortOrder, store = null, brand = null }) {
  const f = { key: name.toLowerCase(), name, amount: null, unit: null, unitText: null, category: 'OTHER', fromRecipes: [],
    checked: false, manual: true, pantryNote: null, sources: [], sortOrder, isDeleted: false };
  if (store) f.store = store;
  if (brand) f.brand = brand;
  return f;
}

/** The collections the rules require `_m` on (the app's stampsModified: core sync/firestoreValues.ts). */
const DELTA_SYNCED = /^(users\/[^/]+\/(recipes|pantry|plan|grocery)|families\/[^/]+\/(plan|grocery|pantry))$/;

/** The website's own list (web/src/firebase.js DELTA_SYNCED), read from its source so the replay follows it: since
 * coquina #154 it also stamps the family's meal wishes and recipe snapshots. */
const WEB_DELTA = (() => {
  const src = require('node:fs').readFileSync(path.join(__dirname, '..', '..', 'web', 'src', 'firebase.js'), 'utf8');
  const m = /const DELTA_SYNCED = \/(.+)\/;/.exec(src);
  if (!m) throw new Error('web/src/firebase.js DELTA_SYNCED not found');
  return new RegExp(m[1]);
})();

describe('write shapes: the app and website still write, everything else is refused (SR-1 / SY-2)', { skip }, () => {
  let env;
  let web;
  let webImport;

  before(async () => {
    const [host, port] = firestoreEmulator().split(':');
    env = await initializeTestEnvironment({ projectId: PROJECT_ID, firestore: { rules: RULES, host, port: Number(port) } });
    const src = path.join(__dirname, '..', '..', 'web', 'src');
    web = await import(pathToFileURL(path.join(src, 'model.js')).href);
    webImport = await import(pathToFileURL(path.join(src, 'fileimport_map.js')).href);
  });

  after(async () => { if (env) await env.cleanup(); });

  const db = (uid = ME) => env.authenticatedContext(uid).firestore();
  const seed = (fn) => env.withSecurityRulesDisabled((ctx) => fn(ctx.firestore()));
  const read = async (p) => {
    let out = null;
    await seed(async (f) => { const s = await getDoc(doc(f, p)); out = s.exists() ? s.data() : null; });
    return out;
  };

  beforeEach(async () => {
    await env.clearFirestore();
    await seed(async (f) => {
      // alice and bob are on the allowlist (the sync gate), and share a family.
      await setDoc(doc(f, 'config/familyAllowlist'), { uids: [ME, OTHER], emails: [] });
      await setDoc(doc(f, `families/${FID}`), { name: 'Fam', memberUids: [ME, OTHER], members: { [ME]: { name: 'Alice' }, [OTHER]: { name: 'Bob' } } });
    });
  });

  // ------------------------------------------------------------------ the app, write for write
  for (const { label, shapes } of APP_FIXTURES) {
    it(`app ${label}: every write shape (${shapes.length}) is accepted, in order`, async () => {
      for (const s of shapes) {
        if (s.seed) await seed((f) => setDoc(doc(f, fill(s.path)), revive(s.seed, { forSeed: true })));
        await assertSucceeds(write(db(), s), `${label}: ${s.name}`);
      }
    });
  }

  it('app: the delta-synced writes all carry `_m`, the others never need it', () => {
    for (const { label, shapes } of APP_FIXTURES) {
      for (const s of shapes) {
        const col = fill(s.path).split('/').slice(0, -1).join('/');
        if (DELTA_SYNCED.test(col) && !(s.data && s.data._m && s.data._m.$serverTimestamp)) {
          throw new Error(`${label}: ${s.name} writes ${col} without _m`);
        }
      }
    }
  });

  // ------------------------------------------------------------------ the website (web/src/firebase.js pushFields)
  /** pushFields: read the doc; a delete is the tombstone (model.js tombstoneWrite, coquina #154), anything else
   * stampedWrite; `_m` on the website's delta-synced paths; set(merge). */
  async function webPush(owner, segment, id, fields, uid = ME) {
    const base = owner.includes('/') ? owner : `users/${owner}`;
    const p = `${base}/${segment}/${id}`;
    const remote = await read(p);
    const spec = fields.isDeleted === true && web.tombstoneSpecFor ? web.tombstoneSpecFor(`${base}/${segment}`) : null;
    const w = spec ? web.tombstoneWrite(remote, spec, Date.now()) : web.stampedWrite(remote, fields, Date.now());
    if (!w) return;
    await assertSucceeds(setDoc(doc(db(uid), p), WEB_DELTA.test(`${base}/${segment}`) ? { ...w, _m: serverTimestamp() } : w,
      { merge: true }), `web ${p} ${Object.keys(fields).join(',')}`);
  }

  it('website: recipes (new, imported, edited, favorite, photo, delete, undo)', async () => {
    const now = Date.now();
    const f = web.newRecipeFields({
      title: 'Soup', description: 'Warm', servings: 4, prepMinutes: 10, cookMinutes: 20, totalMinutes: 30, yieldText: '4 bowls',
      photo: 'https://example.com/soup.jpg', sourceUrl: 'https://example.com/soup', sourceName: 'Example',
      ingredients: [web.parseIngredient('2 cups stock')], steps: [{ text: 'Heat.', section: null }], notes: 'Salt',
      tags: ['soup'], courses: ['DINNER', 'LUNCH'],
    }, now);
    await webPush(ME, 'recipes', 'w1', f);
    await webPush(ME, 'recipes', 'w2', webImport.fieldsFromImported({
      title: 'Imported', description: 'x', ingredients: [{ text: '1 egg' }], steps: [{ text: 'Cook.' }], tags: ['a'],
      rating: 4, favorite: true, notes: 'n', photoLink: 'https://example.com/p.jpg', sourceUrl: 'https://example.com',
    }, now));
    // the Edit dialog (views/recipe.js editDialog + save)
    await webPush(ME, 'recipes', 'w1', { title: 'Tomato soup', description: 'Warmer', servings: 6, prepMinutes: 5,
      cookMinutes: 25, tags: ['soup', 'red'], courses: ['DINNER'], ingredients: [web.parseIngredient('3 cups stock')],
      steps: [{ text: 'Heat well.', section: null }], simplifiedSteps: null, updatedAt: now + 1 });
    await webPush(ME, 'recipes', 'w1', { favorite: true, updatedAt: now + 2 }); // recipe_menu.js
    await webPush(ME, 'recipes', 'w1', { rating: 5, easeRating: 2, notes: 'Good', updatedAt: now + 3 }); // marks
    await webPush(ME, 'recipes', 'w1', { photoRef: 'users/alice/recipes/w1/abc.jpg' }); // family_box.js pull
    await webPush(ME, 'recipes', 'w1', { isDeleted: true }); // deleteDoc = a soft delete
    await webPush(ME, 'recipes', 'w1', { isDeleted: false }); // Undo
    await webPush(ME, 'recipes', 'w1', { title: 'Revived by an edit' }); // stampedWrite adds isDeleted:false
  });

  it('website: grocery, plan and pantry, own and family; meal wishes; Saved in this browser upload', async () => {
    for (const owner of [ME, `families/${FID}`]) {
      await webPush(owner, 'grocery', 'g1', groceryFields({ name: '2 lbs ripe tomatoes', sortOrder: 3, store: 'Kroger', brand: 'Hunt\'s' }));
      await webPush(owner, 'grocery', 'g1', { checked: true });
      await webPush(owner, 'grocery', 'g1', { store: null });
      await webPush(owner, 'grocery', 'g1', { category: 'PRODUCE' });
      await webPush(owner, 'grocery', 'g1', { amount: { min: 3, max: null }, fromRecipes: ['r1'], sources: ['Soup'] });
      await webPush(owner, 'grocery', 'g1', { manual: true });
      await webPush(owner, 'grocery', 'g1', { isDeleted: true });
      await webPush(owner, 'plan', 'p1', web.newPlanFields({ epochDay: 20424, kind: 'RECIPE', title: 'Soup', recipeId: 'r1', course: 'DINNER' }));
      await webPush(owner, 'plan', 'p1', { epochDay: 20425, course: 'LUNCH' });
      await webPush(owner, 'plan', 'p2', web.newPlanFields({ epochDay: 20424, kind: 'NOTE', title: 'Eat out', note: 'Friday' }));
      await webPush(owner, 'plan', 'p1', { isDeleted: true });
      // pantry_core.js newPantryFields, the Edit dialog, containerSaveFields, countFields, barsFields (views/pantry.js)
      await webPush(owner, 'pantry', 'i1', { name: 'Black pepper', category: 'SPICES', level: 'FULL', note: null,
        usesSinceRestock: 0, updatedAt: Date.now(), fraction: 1, isDeleted: false, brand: 'McCormick', quantity: '8 oz' });
      await webPush(owner, 'pantry', 'i1', { name: 'Pepper', category: 'SPICES', brand: null, quantity: '4 oz', note: 'big tin', updatedAt: Date.now() });
      await webPush(owner, 'pantry', 'i1', { level: 'HALF', fraction: 0.6, containers: [1, 0.2], updatedAt: Date.now(), usesSinceRestock: 0 });
      await webPush(owner, 'pantry', 'i1', { count: 2, level: 'FULL', fraction: 1, containers: null, updatedAt: Date.now() });
      await webPush(owner, 'pantry', 'i1', { count: null, level: 'FULL', fraction: 1, containers: [1, 1], updatedAt: Date.now() });
      await webPush(owner, 'pantry', 'i1', { isDeleted: true });
    }
    // copyMine (views/pantry.js): the person's pantry docs copied into the family pantry, own fields only
    const mine = await read(`users/${ME}/pantry/i1`);
    const own = Object.fromEntries(Object.entries(mine).filter(([k]) => k !== 'id' && k !== 'isDeleted' && !k.startsWith('_')));
    await webPush(`families/${FID}`, 'pantry', 'copy1', { ...own, updatedAt: Date.now() });
    // meal wishes (recipe_menu.js, plan.js planWish: pushFields, no _m on mealWishes)
    await webPush(`families/${FID}`, 'mealWishes', 'w1', web.newWishFields({ recipeId: 'r1', title: 'Soup', uid: ME, name: 'Alice', now: Date.now() }));
    await webPush(`families/${FID}`, 'mealWishes', 'w1', { plannedFor: 20424, planEntryId: 'p9' }, OTHER);
    await webPush(`families/${FID}`, 'mealWishes', 'w1', { isDeleted: true }, OTHER);
    // browser_saving.js: a "Saved in this browser" doc moved up (localstore.js fieldsForUpload: all but _ts, id, _m)
    const local = { id: 'b1', _ts: { title: 1 }, _m: 5, ...web.newRecipeFields({ title: 'Local soup' }, 1) };
    const up = Object.fromEntries(Object.entries(local).filter(([k]) => !['_ts', 'id', '_m'].includes(k)));
    await webPush(ME, 'recipes', local.id, up);
  });

  it('website (2026-12-02): plan entries follow a recipe moved into a box (plan_follow.js)', async () => {
    const boxId = 'a3f09c1d2e4b5a6978c0d1e2'; // functions/familyRecipes.js idOf: 24 hex characters
    const r = { id: 'mine1', title: 'Soup', ingredients: [{ raw: '2 cups stock' }], steps: [{ text: 'Heat.' }] };
    for (const owner of [ME, `families/${FID}`]) {
      await webPush(owner, 'plan', 'p1', web.newPlanFields({ epochDay: 20424, kind: 'RECIPE', title: 'Soup', recipeId: 'mine1', course: 'DINNER' }));
      // followMoves / followCopies: one field, the recipe's id in the box (and back to a copy on leaving)
      await webPush(owner, 'plan', 'p1', { recipeId: boxId });
      await webPush(owner, 'plan', 'p1', { recipeId: 'copy1' });
    }
    // The moved recipe as the family's snapshot under its box id (firebase.js shareRecipe)
    await assertSucceeds(setDoc(doc(db(), `families/${FID}/recipes/${boxId}`),
      { id: boxId, ...web.recipeSnapshot(r), sharedBy: ME, sharedAt: Date.now(), _m: serverTimestamp() }, { merge: true }));
    // firebase.js ownPlanIdsOn: the person's own plan entries on a recipe, while the family's plan is on screen
    const { collection, getDocs, query, where } = require('firebase/firestore');
    await webPush(ME, 'plan', 'p2', web.newPlanFields({ epochDay: 20425, kind: 'RECIPE', title: 'Pie', recipeId: 'mine2' }));
    const found = await assertSucceeds(getDocs(query(collection(db(), `users/${ME}/plan`), where('recipeId', '==', 'mine2'))));
    assert.deepEqual(found.docs.map((d) => d.id), ['p2']);
    await assertFails(getDocs(query(collection(db(OTHER), `users/${ME}/plan`), where('recipeId', '==', 'mine2'))));
  });

  it('website: family snapshot, settings, stores, own marks, the sync probe', async () => {
    const r = { id: 'r1', title: 'Soup', ingredients: [{ raw: '2 cups stock' }], steps: [{ text: 'Heat.' }], servings: 4,
      prepMinutes: 5, photo: 'https://example.com/s.jpg', sourceUrl: 'https://example.com' };
    const snap = web.recipeSnapshot(r);
    // firebase.js shareRecipe, and (coquina #123) the whole-recipe `copy` text beside it
    await assertSucceeds(setDoc(doc(db(), `families/${FID}/recipes/r1`), { id: 'r1', ...snap, sharedBy: ME, sharedAt: Date.now() }, { merge: true }));
    await assertSucceeds(setDoc(doc(db(), `families/${FID}/recipes/r1`), { id: 'r1', ...snap, sharedBy: ME, sharedAt: 2,
      copy: JSON.stringify({ at: 2, fields: { title: 'Soup', steps: [{ text: 'Heat.' }] }, tidy: { cleanup: 1 } }) }, { merge: true }));
    // saveAdvanced / saveExperience / saveStores
    await assertSucceeds(setDoc(doc(db(), `users/${ME}/settings/advanced`), { enabled: true, off: 'snap', updatedAt: serverTimestamp() }, { merge: true }));
    await assertSucceeds(setDoc(doc(db(), `users/${ME}/settings/advanced`), { enabled: true, off: '', experience: '', updatedAt: serverTimestamp() }, { merge: true }));
    // "Shopping partner links" (2026-12-03): the app's PartnerLinkSync and the website's savePartnerLinks write it on its
    // own, and it stays when the other switches are saved after it.
    await assertSucceeds(setDoc(doc(db(), `users/${ME}/settings/advanced`), { partnerLinks: false, updatedAt: serverTimestamp() }, { merge: true }));
    await assertSucceeds(setDoc(doc(db(), `users/${ME}/settings/advanced`), { enabled: true, off: 'snap', updatedAt: serverTimestamp() }, { merge: true }));
    assert.equal((await read(`users/${ME}/settings/advanced`)).partnerLinks, false);
    await assertSucceeds(setDoc(doc(db(), `users/${ME}/settings/advanced`), { partnerLinks: true, updatedAt: serverTimestamp() }, { merge: true }));
    await assertSucceeds(setDoc(doc(db(), `users/${ME}/settings/stores`), { v: 1, stores: { kroger: { name: 'Kroger', _ts: { name: 5 } } }, updatedAt: serverTimestamp() }, { merge: true }));
    // saveSharedMarks (firebase.js) and taking them away
    await assertSucceeds(setDoc(doc(db(), `users/${ME}/sharedMarks/g_grp1_r1`), { rating: null, easeRating: 3, favorite: false, notes: '', at: Date.now() }));
    await assertSucceeds(deleteDoc(doc(db(), `users/${ME}/sharedMarks/g_grp1_r1`)));
    // 2026-12-02: saveSharedMark (website) and the app's sharedMarksRemote.put now merge their five keys, so the cook
    // history the server put on a recipe moved into the family box (functions/lib/moveCarry.js) stays. No rules change.
    await seed((f) => setDoc(doc(f, `users/${ME}/sharedMarks/f_fam1_r9`), { rating: 5, easeRating: null, favorite: false, notes: 'moved', cookedCount: 3, makeSecondsTotal: 600, makeTimedCount: 1, at: 1 }));
    await assertSucceeds(setDoc(doc(db(), `users/${ME}/sharedMarks/f_fam1_r9`), { rating: 4, easeRating: 2, favorite: true, notes: 'moved', at: Date.now() }, { merge: true }));
    assert.equal((await read(`users/${ME}/sharedMarks/f_fam1_r9`)).cookedCount, 3);
    // a client still never writes how often it was cooked
    await assertFails(setDoc(doc(db(), `users/${ME}/sharedMarks/f_fam1_r9`), { cookedCount: 4, at: Date.now() }, { merge: true }));
    // Todd (2026-12-06): your own time to make it on a family or group recipe (Your Avg, the after-cook sheet)
    await assertSucceeds(setDoc(doc(db(), `users/${ME}/sharedMarks/f_fam1_r9`), { makeSecondsTotal: 2700, makeTimedCount: 1, at: Date.now() }, { merge: true }));
    await assertSucceeds(setDoc(doc(db(), `users/${ME}/sharedMarks/g_grp1_r2`), { makeSecondsTotal: 5400, makeTimedCount: 2, at: Date.now() }, { merge: true }));
    await assertSucceeds(setDoc(doc(db(), `users/${ME}/sharedMarks/f_fam1_r9`), { makeSecondsTotal: 0, makeTimedCount: 0, at: Date.now() }, { merge: true }));
    // whole numbers, never negative, at most 12 hours a cook, and never in someone else's folder
    await assertFails(setDoc(doc(db(), `users/${ME}/sharedMarks/f_fam1_r9`), { makeSecondsTotal: 90.5, makeTimedCount: 1, at: Date.now() }, { merge: true }));
    await assertFails(setDoc(doc(db(), `users/${ME}/sharedMarks/f_fam1_r9`), { makeSecondsTotal: -60, makeTimedCount: 1, at: Date.now() }, { merge: true }));
    await assertFails(setDoc(doc(db(), `users/${ME}/sharedMarks/f_fam1_r9`), { makeSecondsTotal: 50000, makeTimedCount: 1, at: Date.now() }, { merge: true }));
    await assertFails(setDoc(doc(db(), `users/${ME}/sharedMarks/f_fam1_r9`), { makeSecondsTotal: 600, makeTimedCount: 0, at: Date.now() }, { merge: true }));
    await assertFails(setDoc(doc(db(), 'users/someoneelse/sharedMarks/f_fam1_r9'), { makeSecondsTotal: 600, makeTimedCount: 1, at: Date.now() }, { merge: true }));
    // probeCloudSync: deleting a doc that doesn't exist answers "may this account sync?"
    await assertSucceeds(deleteDoc(doc(db(), `users/${ME}/grocery/_coquinaSyncProbe`)));
    await assertFails(deleteDoc(doc(db('freeuser'), 'users/freeuser/grocery/_coquinaSyncProbe')));
  });

  it('website (2026-12-02 batches): tidy flags, simplified steps, collections, I made this, photo, Rate, block, feedback, deletes', async () => {
    const now = Date.now();
    await webPush(ME, 'recipes', 'b1', web.newRecipeFields({ title: 'Stew', ingredients: [web.parseIngredient('1 onion')], steps: [{ text: 'Cook.', section: null }] }, now));
    await webPush(ME, 'recipes', 'b1', { tidy: { cleanup: now, organize: now } }); // Tidy up's flags (outbox)
    await webPush(ME, 'recipes', 'b1', { simplifiedSteps: [{ text: 'Cook it all.', section: null, ingredientRefs: [], detail: null, highlights: [] }], updatedAt: now });
    await webPush(ME, 'recipes', 'b1', { tags: ['Italian/Pasta/Ravioli', 'weeknight'] }); // collections are tags
    await webPush(ME, 'recipes', 'b1', { cookedCount: 1, updatedAt: now }); // I made this
    await webPush(ME, 'recipes', 'b1', { photoRef: 'users/alice/recipes/b1/abc.jpg' }); // Add photo / Snap
    await webPush(ME, 'recipes', 'b1', { protein: 'Beef', easeRating: 3, makeSecondsTotal: 1800, makeTimedCount: 1 });
    // a retired field on the doc: the website's tombstone clears it with everything else
    await seed((f) => updateDoc(doc(f, `users/${ME}/recipes/b1`), { someRetiredField: 'x' }));
    await webPush(ME, 'recipes', 'b1', { isDeleted: true });
    const gone = await read(`users/${ME}/recipes/b1`);
    if (web.tombstoneWrite && (gone.ingredients !== null || gone.someRetiredField !== null)) throw new Error('tombstone kept content');
    await webPush(ME, 'recipes', 'b1', { isDeleted: false, title: 'Stew', ingredients: [web.parseIngredient('1 onion')] }); // Undo
    // the family: a Sounds good (snapshot + wish), planned by another member, then removed (a tombstone)
    const snap = web.recipeSnapshot({ id: 'b1', title: 'Stew', ingredients: [{ raw: '1 onion' }], steps: [{ text: 'Cook.' }] });
    await assertSucceeds(setDoc(doc(db(), `families/${FID}/recipes/b1`), { id: 'b1', ...snap, sharedBy: ME, sharedAt: now, _m: serverTimestamp() }, { merge: true }));
    await webPush(`families/${FID}`, 'mealWishes', 'sg1', web.newWishFields({ recipeId: 'b1', title: 'Stew', uid: ME, name: 'Alice', now }));
    await webPush(`families/${FID}`, 'mealWishes', 'sg1', { plannedFor: 20424, planEntryId: 'p1' }, OTHER);
    await webPush(`families/${FID}`, 'mealWishes', 'sg1', { isDeleted: true }, OTHER);
    for (const [owner, seg, f] of [[ME, 'pantry', { name: 'Cumin', category: 'SPICES', level: 'FULL', fraction: 1, brand: 'McCormick', quantity: '1.5 oz', note: 'big jar' }],
      [`families/${FID}`, 'grocery', groceryFields({ name: 'milk', sortOrder: 1 })], [`families/${FID}`, 'plan', web.newPlanFields({ epochDay: 20424, title: 'Stew' })]]) {
      await webPush(owner, seg, 'del1', f);
      await webPush(owner, seg, 'del1', { isDeleted: true });
    }
    // Rate (rate_writes.js foodCourtWrite), Report and Block, feedback (feedback.js)
    const rate = await import(pathToFileURL(path.join(__dirname, '..', '..', 'web', 'src', 'rate_writes.js')).href);
    const day = today();
    const w = rate.foodCourtWrite(ME, day, 'r:b1', 'up', now, deleteField());
    await assertSucceeds(setDoc(doc(db(), w.path), w.data, { merge: true }));
    const back = rate.foodCourtWrite(ME, day, 'r:b1', null, now, deleteField());
    await assertSucceeds(setDoc(doc(db(), back.path), back.data, { merge: true }));
    await assertSucceeds(setDoc(doc(db(), `users/${ME}/blocked/${OTHER}`), { name: 'Bob', at: serverTimestamp() }));
    await assertSucceeds(deleteDoc(doc(db(), `users/${ME}/blocked/${OTHER}`)));
    const fb = await import(pathToFileURL(path.join(__dirname, '..', '..', 'web', 'src', 'feedback.js')).href);
    const payload = fb.feedbackPayload({ type: 'bug', message: 'The list jumps.', screen: 'grocery', includeScreen: true, user: { uid: ME, email: null }, browser: { device: 'Web browser', os: 'Linux' } });
    await assertSucceeds(setDoc(doc(db(), 'feedback/web1'), { ...payload, createdAt: serverTimestamp() }));
  });

  // ------------------------------------------------------------------ tombstones (minimal: isDeleted, _ts, _m)
  it('a minimal tombstone ({isDeleted, _ts, _m}, content fields removed) lands everywhere it can be written', async () => {
    const full = { title: 'Soup', notes: 'x', legacyField: 1, _ts: { title: 1, notes: 1 }, _m: Timestamp.fromMillis(1) };
    for (const p of [`users/${ME}/recipes/t1`, `users/${ME}/pantry/t1`, `users/${ME}/plan/t1`, `users/${ME}/grocery/t1`,
      `families/${FID}/plan/t1`, `families/${FID}/grocery/t1`, `families/${FID}/pantry/t1`]) {
      await seed((f) => setDoc(doc(f, p), full));
      // as a replacing set (legacy keys go too)
      await assertSucceeds(setDoc(doc(db(), p), { isDeleted: true, _ts: { isDeleted: 9 }, _m: serverTimestamp() }), p);
      await seed((f) => setDoc(doc(f, p), full));
      // as an update that deletes the content fields
      await assertSucceeds(updateDoc(doc(db(), p), { isDeleted: true, title: deleteField(), notes: deleteField(),
        _ts: { isDeleted: 9 }, _m: serverTimestamp() }), p);
      // a brand new tombstone
      await assertSucceeds(setDoc(doc(db(), `${p}-new`), { isDeleted: true, _ts: { isDeleted: 9 }, _m: serverTimestamp() }), p);
      // ... but never without the server's time
      await assertFails(setDoc(doc(db(), `${p}-new2`), { isDeleted: true, _ts: { isDeleted: 9 } }), p);
    }
    await seed((f) => setDoc(doc(f, `users/${ME}/cooks/t1`), { recipeId: 'r', cookedAt: 1, photoRef: 'x' }));
    await assertSucceeds(setDoc(doc(db(), `users/${ME}/cooks/t1`), { isDeleted: true, _ts: { isDeleted: 9 } }));
  });

  it('a field an older app left on a document never blocks a later write (only keys a write sets are checked)', async () => {
    const p = `users/${ME}/recipes/old`;
    await seed((f) => setDoc(doc(f, p), { title: 'Old', someRetiredField: 'x', _ts: { title: 1 } }));
    await assertSucceeds(setDoc(doc(db(), p), { notes: 'new', _ts: { notes: 2 }, _m: serverTimestamp() }, { merge: true }));
    await assertFails(setDoc(doc(db(), p), { someRetiredField: 'y', _m: serverTimestamp() }, { merge: true }), 'but it cannot be set again');
    // a delete clears it (to null) with the rest, but a delete can never bring in a new unknown field
    await assertFails(setDoc(doc(db(), p), { isDeleted: true, brandNewField: 'x', _m: serverTimestamp() }, { merge: true }), 'no new field on a delete');
    await assertSucceeds(setDoc(doc(db(), p), { isDeleted: true, title: '', notes: null, someRetiredField: null, _ts: { isDeleted: 3 }, _m: serverTimestamp() }, { merge: true }));
  });

  // ------------------------------------------------------------------ refused
  const M = () => ({ _m: serverTimestamp() });

  it('refused: collections nobody uses, deeper paths, and server-only data', async () => {
    const d = db();
    await assertFails(setDoc(doc(d, `users/${ME}/anything/x`), { a: 1 }));
    await assertFails(setDoc(doc(d, `users/${ME}/recipesBackup/x`), { title: 'x', ...M() }));
    await assertFails(setDoc(doc(d, `users/${ME}/recipes/r1/sub/x`), { a: 1 }));
    await assertFails(setDoc(doc(d, `users/${ME}/settings/other`), { enabled: true }));
    await assertSucceeds(getDoc(doc(d, `users/${ME}/anything/x`)), 'the person still reads their own tree');
    // entitlements: the ledger (bought / used / balance / testBought / testRefunded), Play, adaptPending
    for (const [p, v] of [['actions', { bought: 1000, balance: 1000 }], ['actions', { testBought: 0, testRefunded: 0 }],
      ['play', { active: true }], ['adaptPending', { token: 'x' }]]) {
      await assertFails(setDoc(doc(d, `users/${ME}/entitlements/${p}`), v, { merge: true }), p);
    }
    await seed((f) => setDoc(doc(f, `users/${ME}/entitlements/actions`), { bought: 0, used: 0, balance: 0, testBought: 0 }));
    await assertFails(updateDoc(doc(d, `users/${ME}/entitlements/actions`), { testBought: 0 }));
    await assertFails(deleteDoc(doc(d, `users/${ME}/entitlements/actions`)));
    // usage counters, purchases, family membership: no client write anywhere
    await assertFails(setDoc(doc(d, `usage/${ME}_2026-12`), { count: 0 }));
    await assertFails(setDoc(doc(d, 'purchases/p1'), { uid: ME }));
    await assertFails(setDoc(doc(d, `familyMembers/${ME}`), { familyId: 'x' }));
    // other group collections (the catch-all is read-only now)
    await seed((f) => setDoc(doc(f, 'groups/g1'), { name: 'G', ownerUid: ME, memberUids: [ME], members: { [ME]: { role: 'owner' } } }));
    await assertFails(setDoc(doc(d, 'groups/g1/lists/l1'), { a: 1 }));
    await assertFails(setDoc(doc(d, 'groups/g1/anything/x'), { a: 1 }));
  });

  it('refused: the account doc takes only the agreements, stamped with the server time', async () => {
    const d = doc(db(), `users/${ME}`);
    for (const bad of [{ plus: true }, { role: 'admin' }, { tester: false }, { testBought: 0 }, { balance: 99 }, { name: 'A' }]) {
      await assertFails(setDoc(d, bad, { merge: true }), JSON.stringify(bad));
    }
    await assertFails(setDoc(d, { termsVersion: 1, termsAcceptedAt: Timestamp.fromMillis(1) }, { merge: true }));
    await assertFails(setDoc(d, { termsVersion: '1', termsAcceptedAt: serverTimestamp() }, { merge: true }));
    await assertFails(setDoc(doc(db(OTHER), `users/${ME}`), { termsVersion: 1, termsAcceptedAt: serverTimestamp() }, { merge: true }));
    await assertSucceeds(setDoc(d, { aiConsentVersion: 1, aiConsentAt: serverTimestamp() }, { merge: true }));
    // an older app's field on the doc stays, and doesn't stop the agreements
    await seed((f) => updateDoc(doc(f, `users/${ME}`), { legacyName: 'Alice' }));
    await assertSucceeds(setDoc(d, { termsVersion: 2, termsAcceptedAt: serverTimestamp() }, { merge: true }));
  });

  it('refused: `_m` missing, old, in the future, or left behind by a merge (SY-2)', async () => {
    const p = `users/${ME}/recipes/m1`;
    await assertFails(setDoc(doc(db(), p), { title: 'No stamp' }));
    await assertFails(setDoc(doc(db(), p), { title: 'Old stamp', _m: Timestamp.fromMillis(Date.now() - 86_400_000) }));
    await assertFails(setDoc(doc(db(), p), { title: 'Future stamp', _m: Timestamp.fromMillis(Date.now() + 86_400_000) }));
    await assertFails(setDoc(doc(db(), p), { title: 'Not a time', _m: 5 }));
    await assertSucceeds(setDoc(doc(db(), p), { title: 'Now', ...M() }));
    await assertFails(setDoc(doc(db(), p), { title: 'Keeps the old _m' }, { merge: true }));
    await assertFails(updateDoc(doc(db(), p), { title: 'Keeps the old _m' }));
    await assertFails(setDoc(doc(db(), `families/${FID}/plan/x`), { title: 'Family, no stamp' }));
    await assertFails(setDoc(doc(db(), `families/${FID}/pantry/x`), { name: 'Family, no stamp' }));
  });

  it('refused: unknown keys, wrong types and sizes on each sync collection', async () => {
    const big = (n) => 'x'.repeat(n);
    const list = (n) => Array.from({ length: n }, (_, i) => i);
    const cases = [
      [`users/${ME}/recipes/x`, { title: 'x', bogus: 1 }],
      [`users/${ME}/recipes/x`, { title: 5 }],
      [`users/${ME}/recipes/x`, { title: big(1001) }],
      [`users/${ME}/recipes/x`, { notes: big(100_001) }],
      [`users/${ME}/recipes/x`, { ingredients: 'flour' }],
      [`users/${ME}/recipes/x`, { tags: list(501) }],
      [`users/${ME}/recipes/x`, { favorite: 'yes' }],
      [`users/${ME}/recipes/x`, { servings: '4' }],
      [`users/${ME}/recipes/x`, { isDeleted: 'true' }],
      [`users/${ME}/recipes/x`, { _ts: 5 }],
      [`users/${ME}/recipes/x`, { tidy: 'x' }],
      [`users/${ME}/pantry/x`, { name: 'x', price: 3 }],
      [`users/${ME}/pantry/x`, { name: 'x', fraction: 'half' }],
      [`users/${ME}/pantry/x`, { name: big(1001) }],
      [`users/${ME}/pantry/x`, { containers: list(201) }],
      [`users/${ME}/grocery/x`, { name: 'x', aisle: 'A' }],
      [`users/${ME}/grocery/x`, { name: 'x', checked: 1 }],
      [`users/${ME}/grocery/x`, { sources: list(1001) }],
      [`users/${ME}/plan/x`, { title: 'x', when: 'now' }],
      [`users/${ME}/plan/x`, { epochDay: '20424' }],
      [`families/${FID}/plan/x`, { title: 'x', bogus: 1 }],
      [`families/${FID}/grocery/x`, { name: 5 }],
      [`families/${FID}/pantry/x`, { name: 'x', bogus: 1 }],
    ];
    for (const [p, v] of cases) await assertFails(setDoc(doc(db(), p), { ...v, ...M() }), `${p} ${Object.keys(v)}`);
    // not delta-synced: no _m needed, shape still checked
    for (const [p, v] of [
      [`users/${ME}/cooks/x`, { recipeId: 'r', bogus: 1 }],
      [`users/${ME}/cooks/x`, { cookedAt: 'today' }],
      [`users/${ME}/settings/advanced`, { enabled: true, plus: true }],
      [`users/${ME}/settings/advanced`, { enabled: 'yes' }],
      [`users/${ME}/settings/advanced`, { partnerLinks: 'off' }],
      [`users/${ME}/settings/advanced`, { partnerLinks: false, partnerId: 'x' }],
      [`users/${ME}/settings/stores`, { v: 1, stores: 'Kroger' }],
      [`users/${ME}/sharedMarks/k`, { rating: 5, owner: ME }],
      [`users/${ME}/blocked/b`, { name: 'B', at: serverTimestamp(), extra: 1 }],
      [`users/${ME}/blocked/b`, { name: big(201), at: serverTimestamp() }],
      [`users/${ME}/devices/d`, { token: 't', platform: 'android', familyNotify: true, updatedAt: serverTimestamp(), admin: true }],
      [`families/${FID}/mealWishes/x`, { title: 'x', bogus: 1 }],
      [`families/${FID}/recipes/x`, { title: 'x', bogus: 1 }],
      [`families/${FID}/recipes/x`, { title: 'x', copy: big(900_001) }],
    ]) await assertFails(setDoc(doc(db(), p), v), `${p} ${Object.keys(v)}`);
  });

  it('refused: a wish or a snapshot in another member\'s name', async () => {
    await assertFails(setDoc(doc(db(), `families/${FID}/mealWishes/w9`), { recipeId: 'r', title: 'x', wishedBy: OTHER, _ts: {} }));
    await assertSucceeds(setDoc(doc(db(), `families/${FID}/mealWishes/w9`), { recipeId: 'r', title: 'x', wishedBy: ME, _ts: {} }));
    await assertFails(setDoc(doc(db(OTHER), `families/${FID}/mealWishes/w9`), { wishedBy: OTHER }, { merge: true }), 'nor taken over');
    await assertFails(setDoc(doc(db(), `families/${FID}/recipes/r9`), { title: 'x', sharedBy: OTHER, sharedAt: 1 }));
    await assertSucceeds(setDoc(doc(db(), `families/${FID}/recipes/r9`), { title: 'x', sharedBy: ME, sharedAt: 1 }));
  });
});
