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

const SERVER_TS = { $serverTimestamp: true };
const AT = 1_764_633_600_000; // 2025-12-02, a plausible stamp
type Shape = { name: string; path: string; op: 'set' | 'setMerge' | 'update'; data: unknown; seed?: unknown };
const out: Shape[] = [];

const stamped = (fields: Map<string, unknown>, at: number): StampedDoc =>
  ({ fields: fields as StampedDoc['fields'], ts: new Map([...fields.keys()].map((k) => [k, at])) });

/** firestoreRemote.push: returns [data written, the doc after] for a write of [local] over [remote]. */
function push(collectionPath: string, remote: StampedDoc, local: StampedDoc): [Record<string, unknown> | null, StampedDoc] {
  const merged = FieldMerge.merge(remote, local);
  const write = FieldMerge.changes(remote, merged);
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

it('writes the app write shapes', () => {
  // ---- personal sync collections (SyncOutboxWriter + FirestoreSyncService + firestoreRemote.push)
  syncSeries('recipe', 'users/{uid}/recipes', recipeFields, [
    ['an edit', m({ title: 'Bread', notes: 'More salt.', updatedAt: AT + 1 })],
    ['photo backup sets photoRef', m({ photoRef: 'users/u/recipes/r/abc.jpg' })],
    ...(tidy !== undefined ? [['tidy flags', new Map([['tidy', tidy({ cleanup: AT })]])] as [string, Map<string, unknown>]] : []),
    ['tombstone', DELETED],
    ['revive', REVIVED],
  ]);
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
    data: FamilyRecipes.toDoc(FamilyRecipes.of(fullRecipe, '{uid}', AT)) });
  const wish = mealWish('w1', 'r1', 'Bread', '{uid}', { wishedByName: 'Ann', wishedAt: AT });
  const wf = { ...MealWishes.fields(wish), isDeleted: false };
  out.push({ name: 'meal wish', path: 'families/{fid}/mealWishes/w1', op: 'setMerge',
    data: { ...wf, _ts: Object.fromEntries(Object.keys(wf).map((k) => [k, AT])) } });
  // Another member's wish, planned by the writer: the whole wish is written again, wishedBy unchanged.
  const theirs = mealWish('w2', 'r1', 'Bread', '{other}', { wishedByName: 'Bob', wishedAt: AT });
  const theirFields = { ...MealWishes.fields(theirs), isDeleted: false };
  const planned = { ...MealWishes.fields({ ...theirs, plannedFor: 20424, planEntryId: 'pl1' }), isDeleted: false };
  out.push({ name: 'meal wish planned (another member\'s wish: wishedBy unchanged)', path: 'families/{fid}/mealWishes/w2', op: 'setMerge',
    data: { ...planned, _ts: Object.fromEntries(Object.keys(planned).map((k) => [k, AT + 1])) },
    seed: { ...theirFields, _ts: Object.fromEntries(Object.keys(theirFields).map((k) => [k, AT])) } });
  out.push({ name: 'meal wish removed', path: 'families/{fid}/mealWishes/w1', op: 'setMerge',
    data: { isDeleted: true, _ts: { isDeleted: AT + 2 } }, seed: { ...wf, _ts: {} } });

  // ---- literals from apps/mobile/src/services (RN Firebase): same objects, same order
  // cloud.ts agreementsRemote.write (core ai/aiGate.ts Agreements)
  out.push({ name: 'account doc: AI consent', path: 'users/{uid}', op: 'setMerge', data: { aiConsentVersion: 1, aiConsentAt: SERVER_TS } });
  out.push({ name: 'account doc: terms', path: 'users/{uid}', op: 'setMerge', data: { termsVersion: 1, termsAcceptedAt: SERVER_TS } });
  // advancedAccount.ts write()
  out.push({ name: 'settings/advanced', path: 'users/{uid}/settings/advanced', op: 'setMerge',
    data: { enabled: true, off: 'cleanUp,snap', experience: 'herbStarter', updatedAt: SERVER_TS } });
  out.push({ name: 'settings/advanced, never chose Experience', path: 'users/{uid}/settings/advanced', op: 'setMerge',
    data: { enabled: false, off: '', updatedAt: SERVER_TS } });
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

  writeFileSync(process.env.SHAPES_OUT ?? 'app-write-shapes.json', JSON.stringify({
    label: process.env.SHAPES_LABEL ?? 'unknown',
    generatedBy: 'firebase/test/fixtures/appWriteShapes.gen.ts',
    shapes: out,
  }, (_k, v) => (typeof v === 'bigint' ? Number(v) : v), 1) + '\n');
});
