// Generator for app-write-shapes-<label>.json: the EXACT documents the phone app writes to Firestore, built with the
// app's own code (Merpenduous/coquina-app packages/core), so firestore.rules can be tested against them
// (test/writeShapes.rules.test.js). SR-1 / SY-2, 2026-12-02.
//
// Re-generate (from a coquina-app checkout at the commit to capture; store build 1012 = dde97a11, or main):
//   cp <this file> packages/core/test/appWriteShapes.gen.test.ts
//   SHAPES_OUT=/abs/path/app-write-shapes-<label>.json SHAPES_LABEL=<label> npx vitest run test/appWriteShapes.gen.test.ts
//   (run from packages/core; delete the copied file afterwards)
//
// What each entry is: {name, path, op: 'set' | 'setMerge' | 'update', data, seed?}. `path` uses the placeholders
// {uid} (the writer) and {fid} (a family the writer is in). `data` is what the app passes to the SDK; the sentinels
// {"$serverTimestamp": true} and {"$deleteField": true} stand for serverTimestamp() / deleteField(). `seed` = the
// document as it stood before (written with rules off), for updates.
//
// The sync paths (users/{uid}/recipes|pantry|plan|grocery, families/{fid}/plan|grocery|pantry, users/{uid}/cooks)
// replay apps/mobile/src/services/firestoreRemote.ts push(): FieldMerge.merge, FieldMerge.changes, toFirestore, and
// `_m` = serverTimestamp() when stampsModified(path), then set(merge). The few writes that live only in
// apps/mobile/src/services (React Native Firebase, which vitest can't load) are copied as literals with their file.
import { it } from 'vitest';
import { writeFileSync } from 'node:fs';
import { kx } from '../src/kotlin/jsonElement';
import { recipeFromJson, pantryItemFromJson, groceryItemFromJson } from '../src/model/models';
import { planEntryFromJson } from '../src/model/plan';
import { SyncMappers } from '../src/data/syncOutboxWriter';
import { FieldMerge, StampedDocs, type StampedDoc } from '../src/sync/fieldMerge';
import * as values from '../src/sync/firestoreValues';
import { PhotoUpload } from '../src/photo/photoUpload';
import { FamilyRecipes, MealWishes, mealWish } from '../src/family/family';
import { ContentReports } from '../src/safety/safety';
import { FeedbackPayloads } from '../src/feedback/feedback';
import { AdaptConsentStore } from '../src/ai/adaptConsent';

// Builds after 1012 clear a tombstone's content on push (core sync/tombstones.ts, coquina-app #173): loaded when present.
type TombstonesApi = { forPush(p: string, r: StampedDoc, l: StampedDoc): { merged: StampedDoc; write: StampedDoc } };
let Tombstones: TombstonesApi | null = null;

const SERVER_TS = { $serverTimestamp: true };
const AT = 1_764_633_600_000; // 2025-12-02, a plausible stamp
type Shape = { name: string; path: string; op: 'set' | 'setMerge' | 'update'; data: unknown; seed?: unknown };
const out: Shape[] = [];

const stamped = (fields: Map<string, unknown>, at: number): StampedDoc =>
  ({ fields: fields as StampedDoc['fields'], ts: new Map([...fields.keys()].map((k) => [k, at])) });

/** firestoreRemote.push: returns [data written, the doc after] for a write of [local] over [remote]. */
function push(collectionPath: string, remote: StampedDoc, local: StampedDoc): [Record<string, unknown> | null, StampedDoc] {
  let merged: StampedDoc;
  let write: StampedDoc;
  if (Tombstones !== null) ({ merged, write } = Tombstones.forPush(collectionPath, remote, local));
  else {
    merged = FieldMerge.merge(remote, local);
    write = FieldMerge.changes(remote, merged);
  }
  if (StampedDocs.isEmpty(write)) return [null, merged];
  const data = values.toFirestore(write);
  if (values.stampsModified(collectionPath)) data[values.MODIFIED_FIELD] = SERVER_TS;
  return [data, merged];
}

/** A new doc, then edits to it, then a tombstone and a revive, as the outbox sends them. */
function syncSeries(label: string, colPath: string, fields: Map<string, unknown>, edits: [string, Map<string, unknown>][]) {
  const path = `${colPath}/${label}-1`;
  let [data, doc] = push(colPath, StampedDocs.empty, stamped(fields, AT));
  out.push({ name: `${label}: new, every field`, path, op: 'setMerge', data });
  let at = AT;
  for (const [what, f] of edits) {
    at += 1000;
    const seed = values.toFirestore(doc);
    [data, doc] = push(colPath, doc, stamped(f, at));
    if (data !== null) out.push({ name: `${label}: ${what}`, path, op: 'setMerge', data, seed });
  }
}

const ing = (raw: string) => ({ raw, amount: { min: 1.5, max: 2 }, unit: 'CUP', unitText: 'cups', name: 'flour', note: 'sifted', section: 'Dough' });
const step = (text: string) => ({ text, section: 'Dough', ingredientRefs: [0], detail: 'until smooth', highlights: ['smooth'] });
const fullRecipe = recipeFromJson({
  id: 'r', title: 'Grandma\'s bread', description: 'Soft.', photo: 'https://example.com/bread.jpg', photoRef: null,
  prepMinutes: 20, cookMinutes: 40, totalMinutes: 60, servings: 8, yieldText: '1 loaf', sourceUrl: 'https://example.com/r',
  sourceName: 'Example', ingredients: [ing('1 1/2 cups flour'), ing('1 cup milk')], steps: [step('Mix.'), step('Bake.')],
  simplifiedSteps: [step('Mix and bake.')], tags: ['bread', 'baking'], courses: ['BREAKFAST', 'DINNER'], favorite: true,
  rating: 5, notes: 'Use bread flour.', boxId: 'my-box', cookedCount: 3, createdAt: AT, updatedAt: AT, easeRating: 2,
  protein: 'NONE', makeSecondsTotal: 3600, makeTimedCount: 1,
});
const recipeFields = SyncMappers.withoutLocalPhoto('users/u/recipes', SyncMappers.recipeFields(fullRecipe)) as Map<string, unknown>;
const tidy = (SyncMappers as unknown as { tidyElement?: (r: unknown) => unknown }).tidyElement;

const fullPantry = pantryItemFromJson({
  id: 'p', name: 'Black pepper', category: 'SPICES', level: 'LOW', note: 'the big tin', usesSinceRestock: 2, updatedAt: AT,
  fraction: 0.4, count: null, containers: [1.0, 0.4], brand: 'McCormick', quantity: '8 oz',
});
const countedPantry = pantryItemFromJson({ id: 'p', name: 'Tomatoes', category: 'PANTRY', count: 3, updatedAt: AT });
const fullGrocery = groceryItemFromJson({
  id: 'g', key: 'milk', name: 'Milk', amount: { min: 1, max: 2 }, unit: 'GALLON', unitText: 'gal', category: 'DAIRY_EGGS',
  fromRecipes: ['r1'], checked: false, manual: true, pantryNote: 'low at home', sources: ['Bread'], store: 'Kroger',
  brand: 'Horizon', note: 'the big one',
});
const fullPlan = planEntryFromJson({ id: 'pl', epochDay: 20424, kind: 'RECIPE', title: 'Bread', recipeId: 'r1', servings: 4, note: 'double it', makesExtra: true, course: 'DINNER' });

const m = (o: Record<string, unknown>) => new Map(Object.entries(o).map(([k, v]) => [k, kx.from(v)]));
const DELETED = m({ isDeleted: true });
const REVIVED = m({ isDeleted: false });

it('writes the app write shapes', async () => {
  // @ts-ignore: missing in builds up to 1012
  Tombstones = ((await import('../src/sync/tombstones').catch(() => null)) as { Tombstones?: TombstonesApi } | null)?.Tombstones ?? null;
  // familyRemote.ts stamps `_m` on family snapshots and wishes in the same builds (db review CP-4).
  const familyM = Tombstones !== null ? { _m: SERVER_TS } : {};
  // ---- personal sync collections (SyncOutboxWriter + FirestoreSyncService + firestoreRemote.push)
  syncSeries('recipe', 'users/{uid}/recipes', recipeFields, [
    ['an edit', m({ title: 'Bread', notes: 'More salt.', updatedAt: AT + 1 })],
    ['photo backup sets photoRef', m({ photoRef: 'users/u/recipes/r/abc.jpg' })],
    ...(tidy !== undefined ? [['tidy flags', new Map([['tidy', tidy({ cleanup: AT })]])] as [string, Map<string, unknown>]] : []),
    ['tombstone', DELETED],
    ['revive', REVIVED],
  ]);
  {
    const path = 'users/{uid}/recipes/legacy-1';
    const seed = { ...values.toFirestore(stamped(recipeFields, AT)), someRetiredField: 'x', _ts: { ...Object.fromEntries([...recipeFields.keys()].map((k) => [k, AT])), someRetiredField: AT } };
    const remote = values.fromFirestore(seed);
    const [data] = push('users/u/recipes', remote, stamped(DELETED, AT + 5000));
    out.push({ name: 'recipe: tombstone over a doc with a retired field', path, op: 'setMerge', data, seed });
  }
  syncSeries('pantry', 'users/{uid}/pantry', SyncMappers.pantryFields(fullPantry) as Map<string, unknown>, [
    ['level change', m({ level: 'HALF', fraction: 0.6, updatedAt: AT + 1 })],
    ['counted', SyncMappers.pantryFields(countedPantry) as Map<string, unknown>],
    ['tombstone', DELETED],
  ]);
  syncSeries('grocery', 'users/{uid}/grocery', SyncMappers.groceryFields(fullGrocery, 7) as Map<string, unknown>, [
    ['checked', m({ checked: true })],
    ['tombstone', DELETED],
  ]);
  syncSeries('plan', 'users/{uid}/plan', SyncMappers.planFields(fullPlan) as Map<string, unknown>, [
    ['moved', m({ epochDay: 20425, course: 'LUNCH' })],
    ['tombstone', DELETED],
  ]);
  // ---- family shared copies (SyncCollections.pathFor while a family is routed; family pantry after 1012)
  syncSeries('fplan', 'families/{fid}/plan', SyncMappers.planFields(fullPlan) as Map<string, unknown>, [['tombstone', DELETED]]);
  syncSeries('fgrocery', 'families/{fid}/grocery', SyncMappers.groceryFields(fullGrocery, 3) as Map<string, unknown>, [['tombstone', DELETED]]);
  // The family pantry exists only in builds whose stampsModified covers it (after store build 1012, which never writes
  // families/{fid}/pantry: its SyncCollections.familyShared is plan and grocery only).
  if (values.stampsModified('families/f/pantry')) {
    syncSeries('fpantry', 'families/{fid}/pantry', SyncMappers.pantryFields(fullPantry) as Map<string, unknown>, [['tombstone', DELETED]]);
  }
  // ---- cook log (photoUpload.ts: cookDocFields; repositories.ts: a merged recipe's cooks; the photo taken back)
  const cook = { id: 'c', recipeId: 'r1', cookedAt: AT, rating: 4, note: 'Good', photo: null, photoRef: null, ownerUid: null };
  syncSeries('cook', 'users/{uid}/cooks', PhotoUpload.cookDocFields(cook, 'users/u/cooks/c/abc.jpg') as Map<string, unknown>, [
    ['recipe moved', m({ recipeId: 'r2' })],
    ['photo gone', new Map<string, unknown>([['photoRef', kx.NULL], ['isDeleted', kx.bool(true)]])],
  ]);

  // ---- familyRemote.ts putRecipe (setDoc merge of FamilyRecipes.toDoc) and putWish
  out.push({ name: 'family snapshot', path: 'families/{fid}/recipes/r1', op: 'setMerge',
    data: { ...FamilyRecipes.toDoc(FamilyRecipes.of(fullRecipe, '{uid}', AT)), ...familyM } });
  const wish = mealWish('w1', 'r1', 'Bread', '{uid}', { wishedByName: 'Ann', wishedAt: AT });
  const wf = { ...MealWishes.fields(wish), isDeleted: false };
  out.push({ name: 'meal wish', path: 'families/{fid}/mealWishes/w1', op: 'setMerge',
    data: { ...wf, _ts: Object.fromEntries(Object.keys(wf).map((k) => [k, AT])), ...familyM } });
  // Another member's wish, planned by the writer: the whole wish is written again, wishedBy unchanged.
  const theirs = mealWish('w2', 'r1', 'Bread', '{other}', { wishedByName: 'Bob', wishedAt: AT });
  const theirFields = { ...MealWishes.fields(theirs), isDeleted: false };
  const planned = { ...MealWishes.fields({ ...theirs, plannedFor: 20424, planEntryId: 'pl1' }), isDeleted: false };
  out.push({ name: 'meal wish planned (another member\'s wish: wishedBy unchanged)', path: 'families/{fid}/mealWishes/w2', op: 'setMerge',
    data: { ...planned, _ts: Object.fromEntries(Object.keys(planned).map((k) => [k, AT + 1])), ...familyM },
    seed: { ...theirFields, _ts: Object.fromEntries(Object.keys(theirFields).map((k) => [k, AT])) } });
  // putWish(deleted): from coquina-app #173 every field but the id is cleared (null) with the delete's stamp.
  const gone: Record<string, unknown> = Tombstones !== null
    ? { ...Object.fromEntries(Object.keys(MealWishes.fields(wish)).filter((k) => k !== 'id').map((k) => [k, null])), isDeleted: true }
    : { isDeleted: true };
  out.push({ name: 'meal wish removed', path: 'families/{fid}/mealWishes/w1', op: 'setMerge',
    data: { ...gone, _ts: Object.fromEntries(Object.keys(gone).map((k) => [k, AT + 2])), ...familyM }, seed: { ...wf, _ts: {} } });
  out.push({ name: 'another member\'s wish removed', path: 'families/{fid}/mealWishes/w2', op: 'setMerge',
    data: { ...gone, _ts: Object.fromEntries(Object.keys(gone).map((k) => [k, AT + 2])), ...familyM },
    seed: { ...theirFields, _ts: {} } });

  // ---- literals from apps/mobile/src/services (RN Firebase): same objects, same order
  // cloud.ts agreementsRemote.write (core ai/aiGate.ts Agreements)
  out.push({ name: 'account doc: AI consent', path: 'users/{uid}', op: 'setMerge', data: { aiConsentVersion: 1, aiConsentAt: SERVER_TS } });
  out.push({ name: 'account doc: terms', path: 'users/{uid}', op: 'setMerge', data: { termsVersion: 1, termsAcceptedAt: SERVER_TS } });
  // advancedAccount.ts write()
  out.push({ name: 'settings/advanced', path: 'users/{uid}/settings/advanced', op: 'setMerge',
    data: { enabled: true, off: 'cleanUp,snap', experience: 'herbStarter', updatedAt: SERVER_TS } });
  out.push({ name: 'settings/advanced, never chose Experience', path: 'users/{uid}/settings/advanced', op: 'setMerge',
    data: { enabled: false, off: '', updatedAt: SERVER_TS } });
  // advancedAccount.ts PartnerLinkSync (core shop/partnerLinkSync.ts; 2026-12-03): the "Shopping partner links" switch
  out.push({ name: 'settings/advanced: partnerLinks', path: 'users/{uid}/settings/advanced', op: 'setMerge',
    data: { partnerLinks: false, updatedAt: SERVER_TS } });
  // storeSync.ts (core grocery/storeSync.ts entryDoc; after 1012)
  out.push({ name: 'settings/stores', path: 'users/{uid}/settings/stores', op: 'setMerge', data: { v: 1, stores: {
    'azure standard': { name: 'Azure Standard', order: 0, sort: 'AISLE', path: null, deleted: false, _ts: { name: AT, order: AT, sort: AT, path: 0, deleted: 0 } },
    kroger: { name: 'Kroger', order: 1, sort: 'PATH', path: '{"v":1,"aisles":["Produce","Dairy"]}', deleted: false, _ts: { name: AT, order: AT, sort: AT, path: AT, deleted: 0 } },
  }, updatedAt: SERVER_TS } });
  // sharedMarksRemote.ts put
  out.push({ name: 'sharedMarks', path: 'users/{uid}/sharedMarks/f_fam1_r1', op: 'set',
    data: { rating: 4, easeRating: null, favorite: true, notes: 'Less salt next time.', at: AT } });
  // safetyRemote.ts block
  out.push({ name: 'blocked', path: 'users/{uid}/blocked/someone', op: 'set', data: { name: 'Someone', at: SERVER_TS } });
  // familyNotify.ts firestoreDeviceDocs().put (core notify/familyNotify.ts data)
  out.push({ name: 'device', path: 'users/{uid}/devices/dev1', op: 'set',
    data: { token: 'fcm-token-'.padEnd(160, 'x'), platform: 'android', familyNotify: true, updatedAt: SERVER_TS } });
  // foodCourtRemote.ts vote and take-back
  out.push({ name: 'foodCourt vote', path: 'users/{uid}/foodCourt/{today}', op: 'setMerge', data: { votes: { 'r:r1': 'up' }, at: AT } });
  out.push({ name: 'foodCourt take back', path: 'users/{uid}/foodCourt/{today}', op: 'setMerge', data: { votes: { 'r:r1': { $deleteField: true } }, at: AT } });

  // cloud.ts adaptConsent create (core ai/adaptConsent.ts fields + acceptedAt: serverTimestamp())
  out.push({ name: 'consents/adapt_v*', path: `users/{uid}/consents/${AdaptConsentStore.docId}`, op: 'set',
    data: { ...new AdaptConsentStore(null, null, null, () => 'android', () => '2.0.0 (1012)').fields(), acceptedAt: SERVER_TS } });
  // safetyRemote.ts report (core safety ContentReports.fields + createdAt)
  out.push({ name: 'report', path: 'reports/{auto}', op: 'set',
    data: { ...ContentReports.fields(ContentReports.of('groupRecipe', 'groups/g1/recipes/r1', { targetOwnerUid: '{other}', reason: 'spam', note: 'not a recipe' }), '{uid}'), createdAt: SERVER_TS } });
  // feedbackRemote.ts sendFeedbackDoc (core FeedbackPayloads.toFields + createdAt)
  out.push({ name: 'feedback', path: 'feedback/{auto}', op: 'set',
    data: { ...FeedbackPayloads.toFields(FeedbackPayloads.build('BUG', 'The timer stops.', 'Cook', true,
      { appVersion: '2.0.0', device: 'Pixel', os: 'Android 15' } as never, { uid: '{uid}', email: null } as never)), createdAt: SERVER_TS } });

  writeFileSync(process.env.SHAPES_OUT ?? 'app-write-shapes.json', JSON.stringify({
    label: process.env.SHAPES_LABEL ?? 'unknown',
    generatedBy: 'firebase/test/fixtures/appWriteShapes.gen.ts',
    shapes: out,
  }, (_k, v) => (typeof v === 'bigint' ? Number(v) : v), 1) + '\n');
});
