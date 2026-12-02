// Generator for app-class-share-shapes-<label>.json: the EXACT documents the phone app writes to a Cooking Class's box
// (groups/{gid}/recipes/{id}), built with the app's own code (Merpenduous/coquina-app packages/core), so the teacher-only
// rule can be tested against them (test/classTeacherAdds.rules.test.js). Todd, 2026-12-02: "cooking class - add
// recipe is teacher only".
//
// Re-generate (from a coquina-app checkout at the commit to capture; store build 1012 = dde97a11, or main):
//   cp <this file> packages/core/test/appClassShareShapes.gen.test.ts
//   SHAPES_OUT=/abs/path/app-class-share-shapes-<label>.json SHAPES_LABEL=<label> npx vitest run test/appClassShareShapes.gen.test.ts
//   (run from packages/core; delete the copied file afterwards)
//
// Each entry is {name, path, op: 'setMerge', data, seed?} like app-write-shapes-*.json. `path` uses {gid} (the class)
// and {rid} (the recipe). The app's GroupsRepository.shareRecipe / markTidy / unshareRecipe queue GroupDocs.shareFields /
// the `tidy` field / GroupDocs.unshareFields in the outbox, and apps/mobile/src/services/firestoreRemote.ts push()
// sends them: FieldMerge.merge, FieldMerge.changes (Tombstones.forPush where it exists), toFirestore, set(merge). A
// group's recipes are not delta-synced (no `_m`). `seed` = the document as it stood before, for the later writes.
import { it } from 'vitest';
import { writeFileSync } from 'node:fs';
import { copyRecipe, recipeFromJson } from '../src/model/models';
import { SyncMappers } from '../src/data/syncOutboxWriter';
import { FieldMerge, StampedDocs, type StampedDoc } from '../src/sync/fieldMerge';
import * as values from '../src/sync/firestoreValues';
import { GroupDocs } from '../src/groups/groupDocs';
import { groupRecipe } from '../src/groups/groups';

type TombstonesApi = { forPush(p: string, r: StampedDoc, l: StampedDoc): { merged: StampedDoc; write: StampedDoc } };
let Tombstones: TombstonesApi | null = null;

const SERVER_TS = { $serverTimestamp: true };
const AT = 1_764_633_600_000;
type Shape = { name: string; path: string; op: 'setMerge'; data: unknown; seed?: unknown };
const out: Shape[] = [];

const stamped = (fields: Map<string, unknown>, at: number): StampedDoc =>
  ({ fields: fields as StampedDoc['fields'], ts: new Map([...fields.keys()].map((k) => [k, at])) });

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

const ing = (raw: string) => ({ raw, amount: { min: 1.5, max: 2 }, unit: 'CUP', unitText: 'cups', name: 'flour', note: 'sifted', section: 'Dough' });
const step = (text: string) => ({ text, section: 'Dough', ingredientRefs: [0], detail: 'until smooth', highlights: ['smooth'] });
const fullRecipe = recipeFromJson({
  id: 'r', title: 'Grandma\'s bread', description: 'Soft.', photo: 'https://example.com/bread.jpg', photoRef: null,
  prepMinutes: 20, cookMinutes: 40, totalMinutes: 60, servings: 8, yieldText: '1 loaf', sourceUrl: 'https://example.com/r',
  sourceName: 'Example', ingredients: [ing('1 1/2 cups flour'), ing('1 cup milk')], steps: [step('Mix.'), step('Bake.')],
  simplifiedSteps: [step('Mix and bake.')], tags: ['bread', 'baking'], courses: ['BREAKFAST', 'DINNER'], favorite: true,
  rating: 5, notes: 'Use bread flour.', boxId: 'my-box', cookedCount: 3, createdAt: AT, updatedAt: AT,
});

it('writes the app class share shapes', async () => {
  // @ts-ignore: missing in builds up to 1012
  Tombstones = ((await import('../src/sync/tombstones').catch(() => null)) as { Tombstones?: TombstonesApi } | null)?.Tombstones ?? null;
  const col = 'groups/{gid}/recipes';
  const path = `${col}/{rid}`;
  // {uid} = the writer: the teacher in one replay, a member in the other.
  const share = (r: typeof fullRecipe) =>
    GroupDocs.shareFields(groupRecipe('g', { ...GroupDocs.forGroup(r), boxId: 'g' }, '{uid}', { ownerName: 'Ann', sharedAt: AT })) as Map<string, unknown>;
  let at = AT;
  let [data, doc] = push(col, StampedDocs.empty, stamped(share(fullRecipe), at));
  out.push({ name: 'share: a new recipe (Share recipes, + on the class box, an import to it, Copy to)', path, op: 'setMerge', data });
  const step2 = (name: string, f: Map<string, unknown>) => {
    at += 1000;
    const seed = values.toFirestore(doc);
    [data, doc] = push(col, doc, stamped(f, at));
    if (data !== null) out.push({ name, path, op: 'setMerge', data, seed });
  };
  step2('share again: an edit of their own recipe (Edit, Simplify steps, Tidy up save)', share(copyRecipe(fullRecipe, { title: 'Bread', description: 'Softer.', updatedAt: AT + 1 })));
  const tidy = (SyncMappers as unknown as { tidyElement?: (r: unknown) => unknown }).tidyElement;
  if (tidy !== undefined) step2('tidy flags (markTidy)', new Map([['tidy', tidy({ cleanup: AT })]]));
  step2('unshare (take it out)', GroupDocs.unshareFields() as Map<string, unknown>);
  step2('share again after taking it out (puts it back)', share(fullRecipe));
  writeFileSync(process.env.SHAPES_OUT ?? 'app-class-share-shapes.json', JSON.stringify({
    label: process.env.SHAPES_LABEL ?? 'unknown',
    note: 'Made by test/fixtures/appClassShareShapes.gen.ts from coquina-app packages/core; {uid} = the writer.',
    shapes: out,
  }, null, 1) + '\n');
});
