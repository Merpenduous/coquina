// Export my recipes: the phone app's own export (coquina-app packages/core CoquinaExport, the .coquina layout: a zip of
// manifest.json, recipes.json, cooks.json and, when ticked, plan.json, pantry.json, grocery.json), built in this browser
// and downloaded as a .zip. Import a file (here or in the app) reads it back. A chunk loaded only when someone exports.
import { CoquinaExport } from '@coquina/core-src/importer/file/coquinaBoxWriter';
import { memoryFiles } from '@coquina/core-src/data/filePort';
import { recipeFromJson, pantryItemFromJson, groceryItemFromJson } from '@coquina/core-src/model/models';
import { planEntryFromJson } from '@coquina/core-src/model/plan';

/** Synced docs (the app's toJson plus _ts / _m / isDeleted) as app records; one that won't read is counted, not fatal. */
function decode(docs, fromJson) {
  const out = [];
  let skipped = 0;
  for (const d of docs) {
    const { _ts, _m, isDeleted, ...rest } = d;
    try { out.push(fromJson(rest)); } catch { skipped += 1; }
  }
  return { out, skipped };
}

const two = (n) => (n < 10 ? `0${n}` : `${n}`);
export const zipName = (d) => `Coquina-${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())}.zip`;

/**
 * Builds the export. [data] has arrays of synced docs: recipes, and plan / pantry / grocery or null when not ticked.
 * Returns {bytes, name, counts, skipped}.
 */
export async function buildExport(data, now = new Date()) {
  const recipes = decode(data.recipes, (j) => recipeFromJson(j));
  const plan = data.plan ? decode(data.plan, planEntryFromJson) : null;
  const pantry = data.pantry ? decode(data.pantry, pantryItemFromJson) : null;
  const grocery = data.grocery ? decode(data.grocery, groceryItemFromJson) : null;
  const files = memoryFiles();
  const out = '/export/out.zip';
  const result = await CoquinaExport.write(files, {
    outPath: out, app: 'website', exportedAt: now.getTime(),
    recipes: recipes.out.filter((r) => r.boxId === 'my-box')
      .sort((a, b) => (a.createdAt - b.createdAt) || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0)),
    cooks: [], plan: plan?.out ?? null, pantry: pantry?.out ?? null, grocery: grocery?.out ?? null, stores: null,
  });
  return {
    bytes: files.read(out), name: zipName(now), result,
    skipped: recipes.skipped + (plan?.skipped || 0) + (pantry?.skipped || 0) + (grocery?.skipped || 0),
  };
}
