// Clean up pantry on the website (Todd 2026-12-02: "can you clean up my pantry and split out brand into the field").
// The plan is the app's (coquina-app packages/core/src/pantry/pantryCleanUp.ts); this checks the website's saves
// (src/pantry_cleanup.js) always, and, when the app's core is at hand (COQUINA_CORE_DIR, web/.core as CI clones it at
// coquina-core.ref, or the coquina-app checkout beside this repo), parity: the core bundled exactly as build.mjs bundles
// it, the app's shared name cases (test/pantry/pantryCleanUp.cases.json) and a whole clean-up run on synced documents.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { cleanUpSaves, undoSaves, pantryDocFields } from '../src/pantry_cleanup.js';

const web = join(dirname(fileURLToPath(import.meta.url)), '..');

const row = (id, name, more = {}) => ({
  id, name, category: 'SPICES', level: 'FULL', fraction: 1, note: null, usesSinceRestock: 0, updatedAt: 1,
  count: null, containers: null, brand: null, quantity: null, ...more,
});

test('saves: only the fields that changed, with updatedAt; a merged-away row is removed', () => {
  const before = row('a', 'McCormick Ground Cumin', { category: 'FRIDGE' });
  const after = { ...before, name: 'Ground Cumin', brand: 'McCormick', category: 'SPICES' };
  const gone = row('b', 'Ground cumin');
  assert.deepEqual(cleanUpSaves([{ before, after }, { before: gone, after: null }], 5), [
    { id: 'a', fields: { name: 'Ground Cumin', category: 'SPICES', brand: 'McCormick', updatedAt: 5 } },
    { id: 'b', remove: true },
  ]);
});

test('a merge\'s kept row saves its containers, level and fraction', () => {
  const before = row('a', 'Cumin', { level: 'HALF', fraction: 0.6 });
  const after = { ...before, level: 'FULL', fraction: 1, containers: [0.6, 1] };
  assert.deepEqual(cleanUpSaves([{ before, after }], 7), [{ id: 'a', fields: { level: 'FULL', fraction: 1, containers: [0.6, 1], updatedAt: 7 } }]);
});

test('Undo: edited fields back; a removed row comes back whole and undeleted', () => {
  const before = row('a', 'McCormick Ground Cumin');
  const after = { ...before, name: 'Ground Cumin', brand: 'McCormick' };
  const gone = row('b', 'Ground cumin', { level: 'LOW', fraction: 0.2 });
  const u = undoSaves([{ before, after }, { before: gone, after: null }], 9);
  assert.deepEqual(u[0], { id: 'a', fields: { name: 'McCormick Ground Cumin', brand: null, updatedAt: 9 } });
  assert.deepEqual(u[1], { id: 'b', fields: { ...pantryDocFields(gone), isDeleted: false, updatedAt: 9 } });
});

// ------------------------------------------------------------------------------------------------ parity with the app

const coreDir = [process.env.COQUINA_CORE_DIR, join(web, '.core', 'packages', 'core'), join(web, '..', '..', 'coquina-app', 'packages', 'core')]
  .filter(Boolean)
  .find((d) => existsSync(join(d, 'src', 'pantry', 'pantryCleanUp.ts')));

/** The website's Pantry chunk (src/pantry_core.js) with the app's core, bundled as build.mjs does. */
async function bundledPantryCore() {
  const { build } = await import('esbuild');
  const corePlugin = {
    name: 'coquina-core',
    setup(b) {
      b.onResolve({ filter: /^@coquina\/core-src\// }, (a) => ({ path: join(coreDir, 'src', `${a.path.slice('@coquina/core-src/'.length)}.ts`) }));
    },
  };
  const out = await build({
    stdin: {
      contents: "export * from './src/pantry_core.js'; export { splitBrandFromName, KNOWN_BRANDS } from '@coquina/core-src/pantry/brand';",
      resolveDir: web,
      loader: 'js',
    },
    plugins: [corePlugin],
    nodePaths: [join(web, 'node_modules')],
    bundle: true,
    format: 'esm',
    platform: 'node',
    write: false,
    logLevel: 'silent',
  });
  return import(`data:text/javascript;base64,${Buffer.from(out.outputFiles[0].text).toString('base64')}`);
}

const skip = coreDir ? false : 'the app\'s core with pantryCleanUp.ts was not found (coquina-core.ref predates it)';
// COQUINA_CORE_REQUIRED=1 (CI) only fails when there is no core checkout at all. A checkout at a coquina-core.ref from
// before coquina-app#162 has no pantryCleanUp.ts yet: build.mjs then uses its stand-in (src/core_pending.js) and the
// page keeps Fix categories, so these parity tests skip until the ref is bumped past #162.
const anyCore = [process.env.COQUINA_CORE_DIR, join(web, '.core', 'packages', 'core')]
  .some((d) => d && existsSync(join(d, 'src')));
if (skip && !anyCore && process.env.COQUINA_CORE_REQUIRED === '1') throw new Error(skip);

test('parity: the app\'s shared name cases split the same way here', { skip }, async () => {
  const core = await bundledPantryCore();
  const { names } = JSON.parse(readFileSync(join(coreDir, 'test', 'pantry', 'pantryCleanUp.cases.json'), 'utf8'));
  assert.ok(names.length > 20);
  for (const [[name, brand, quantity], want] of names) {
    assert.deepEqual([name, brand, quantity, core.splitBrandFromName(name, brand, quantity)], [name, brand, quantity, want]);
  }
  // One brand list, the app's.
  assert.ok(core.KNOWN_BRANDS.includes('Kirkland Signature') && core.KNOWN_BRANDS.includes('Clabber Girl'));
});

test('parity: a whole clean-up on synced documents, then a second run changes nothing', { skip }, async () => {
  const core = await bundledPantryCore();
  // Firestore documents as the website reads them (users/{uid}/pantry), some fields missing as older phones leave them.
  const docs = new Map(Object.entries({
    a: { name: 'McCormick Ground Cumin', category: 'SPICES', level: 'FULL', fraction: 1 },
    b: { name: 'Ground cumin', category: 'SPICES', level: 'LOW', fraction: 0.2 },
    c: { name: 'McCormick Montreal Chicken Seasoning', category: 'FRIDGE', level: 'FULL' },
    d: { name: "Lawry's Seasoned Salt 8 oz", category: 'SPICES', level: 'FULL', note: 'top shelf' },
    e: { name: 'Pepper', category: 'SPICES', level: 'FULL' },
    f: { name: 'V8 Original', category: 'FRIDGE', level: 'FULL', brand: 'V8' },
  }).map(([id, d]) => [id, { id, ...d }]));
  const items = () => [...docs.values()].filter((d) => !d.isDeleted).map(core.asPantryItem);
  const plan = core.planPantryCleanUp(items());
  assert.deepEqual(plan.edits.map(core.PantryCleanUpWords.editLine), [
    "Lawry's Seasoned Salt 8 oz → Seasoned Salt",
    'McCormick Ground Cumin → Ground Cumin',
    'McCormick Montreal Chicken Seasoning → Montreal Chicken Seasoning',
  ]);
  assert.deepEqual(plan.edits.map(core.PantryCleanUpWords.editDetail), ["Brand: Lawry's · Size: 8 oz", 'Brand: McCormick', 'Brand: McCormick · Fridge → Spices']);
  assert.deepEqual(plan.merges.map(core.PantryCleanUpWords.mergeLine), ['Ground Cumin ×2 → one item with 2 containers']);
  // Applied as the page applies it (pushFields merges fields, deleteDoc tombstones).
  for (const s of core.cleanUpSaves(core.pantryCleanUpWrites(plan, new Set()), 100)) {
    if (s.remove) docs.get(s.id).isDeleted = true;
    else Object.assign(docs.get(s.id), s.fields);
  }
  const now = items().map((p) => [p.name, p.brand, p.quantity, p.category, p.note]).sort();
  assert.deepEqual(now, [
    ['Ground Cumin', 'McCormick', null, 'SPICES', null],
    ['Montreal Chicken Seasoning', 'McCormick', null, 'SPICES', null],
    ['Pepper', null, null, 'SPICES', null],
    ['Seasoned Salt', "Lawry's", '8 oz', 'SPICES', 'top shelf'],
    ['V8 Original', 'V8', null, 'FRIDGE', null],
  ]);
  assert.deepEqual(items().find((p) => p.name === 'Ground Cumin').containers, [1, 0.2]);
  const again = core.planPantryCleanUp(items());
  assert.deepEqual([again.edits.length, again.merges.length], [0, 0]);
});

test('parity: unticking a rename drops the merge it made', { skip }, async () => {
  const core = await bundledPantryCore();
  const items = [
    core.asPantryItem({ id: 'a', name: 'McCormick Ground Cumin', category: 'SPICES', level: 'FULL' }),
    core.asPantryItem({ id: 'b', name: 'Ground cumin', category: 'SPICES', level: 'LOW' }),
  ];
  const plan = core.planPantryCleanUp(items);
  const off = new Set([core.pantryCleanUpEditKey(plan.edits[0])]);
  assert.equal(core.planPantryCleanUp(items, off).merges.length, 0);
  assert.equal(core.pantryCleanUpWrites(core.planPantryCleanUp(items, off), off).length, 0);
});
