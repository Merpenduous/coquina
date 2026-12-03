// Bug hunt p4 (2026-12-03): a pasted list became one item holding every line. The website's add boxes (List, Pantry)
// split it the app's way (src/pasted_lines.js, the core's grocery/pastedLines.ts written out), against the same golden
// answers; the List's "At home" uses its own place's pantry (src/list_pantry.js).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { PastedLines, pastedLinesOf } from '../src/pasted_lines.js';
import { listPantryDocs } from '../src/list_pantry.js';
import { importWithCore } from './core_bundle.js';

const here = dirname(fileURLToPath(import.meta.url));
const fixtureText = readFileSync(join(here, 'fixtures', 'pasted_lines_golden.json'), 'utf8');
const golden = JSON.parse(fixtureText);

test("the golden file is the core's, byte for byte, wherever the core is checked out with it", (t) => {
  const found = [process.env.COQUINA_CORE_DIR, join(here, '..', '.core', 'packages', 'core'), join(here, '..', '..', '..', 'coquina-app', 'packages', 'core')]
    .filter(Boolean).map((d) => join(d, 'test', 'fixtures', 'grocery', 'pasted_lines_golden.json')).find((p) => existsSync(p));
  if (!found) {
    t.skip('no core checkout with the golden file (coquina-core.ref predates it)');
    return;
  }
  assert.equal(readFileSync(found, 'utf8'), fixtureText);
});

test('golden: split', () => {
  for (const c of golden.split) assert.deepEqual(PastedLines.split(c.text), c.expect, c.name);
});

test('golden: more than three lines ask "Add N items?"', () => {
  for (const c of golden.confirm) {
    assert.equal(PastedLines.needsConfirm(c.lines), c.needs, JSON.stringify(c));
    if (c.title) assert.equal(PastedLines.confirmTitle(c.lines.length), c.title);
    if (c.body) assert.equal(PastedLines.confirmBody(c.lines), c.body);
    if (c.button) assert.equal(PastedLines.confirmButton(c.lines.length), c.button);
  }
});

test('a paste into a one-line box: the clipboard\'s lines, with what was typed around the selection', () => {
  const box = (value, start = value.length, end = start) => ({ value, selectionStart: start, selectionEnd: end });
  assert.equal(pastedLinesOf(box(''), 'just eggs'), null); // one line: the browser pastes it
  assert.equal(pastedLinesOf(box(''), 'eggs\n\n'), null); // one item after all
  assert.deepEqual(pastedLinesOf(box(''), '• Cereal\n• Ground turkey\r\n• Oranges'), ['Cereal', 'Ground turkey', 'Oranges']);
  assert.deepEqual(pastedLinesOf(box('2 lb '), 'chicken\nrice'), ['2 lb chicken', 'rice']);
  assert.deepEqual(pastedLinesOf(box('old text', 0, 8), 'milk\nbread'), ['milk', 'bread']); // the selection is replaced
});

test("At home on the List: the list's own place's pantry", () => {
  const me = new Map([['m1', { name: 'Butter' }]]);
  const fam = new Map([['f1', { name: 'Onions' }]]);
  const base = { pantry: me, familyPantry: fam, familyShare: 'families/F', space: 'users/U' };
  assert.equal(listPantryDocs(base), me); // the person's own list
  assert.equal(listPantryDocs({ ...base, space: 'families/F' }), fam); // the family list
  assert.equal(listPantryDocs({ ...base, space: 'families/F', familyPantry: new Map() }).size, 0); // empty: skips nothing
  assert.equal(listPantryDocs({ ...base, familyShare: null, space: 'users/U' }), me); // no family sharing
  assert.equal(listPantryDocs({}).size, 0);
});

test('At home with the core: the family list with an empty family pantry skips nothing; with its own, only those', async (t) => {
  const web = await importWithCore('src/grocery_core.js');
  if (!web) { t.skip('core not here'); return; }
  const g = (id, name) => ({ id, key: web.groceryKey(name), name, sources: ['recipe:r'] });
  const docs = [g('a', 'Butter'), g('b', 'Bread'), g('c', 'Onions')];
  const me = new Map([['m1', { id: 'm1', name: 'Butter', level: 'FULL' }], ['m2', { id: 'm2', name: 'Bread', level: 'FULL' }]]);
  const state = { pantry: me, familyPantry: new Map(), familyShare: 'families/F', space: 'families/F' };
  assert.deepEqual(web.splitAtHome(docs, [...listPantryDocs(state).values()])[1].map((x) => x.id), []);
  state.familyPantry = new Map([['f1', { id: 'f1', name: 'Onions', level: 'FULL' }]]);
  assert.deepEqual(web.splitAtHome(docs, [...listPantryDocs(state).values()])[1].map((x) => x.id), ['c']);
  state.space = 'users/U';
  assert.deepEqual(web.splitAtHome(docs, [...listPantryDocs(state).values()])[1].map((x) => x.id).sort(), ['a', 'b']);
});
