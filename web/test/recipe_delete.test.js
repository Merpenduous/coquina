// Deleting a recipe (src/views/recipe.js). 2026-12-12: when the delete failed the page said "Couldn't delete", then
// went to the recipe box and said "Recipe deleted" with an Undo, while the recipe was still there.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const src = readFileSync(new URL('../src/views/recipe.js', import.meta.url), 'utf8').replace(/\r\n/g, '\n');
const body = src.slice(src.indexOf('async function remove(r) {'), src.indexOf("action: 'Undo'", src.indexOf('async function remove(r) {')));

test('a failed delete stops there: no "Recipe deleted", no leaving the page', () => {
  assert.ok(body.length > 0);
  assert.doesNotMatch(body, /deleteDoc\([^\n]*\.catch\(/);
  assert.match(body, /catch \{\n\s*toast\("Couldn't delete\. Try again\."\);\n\s*return;\n\s*\}/);
  assert.ok(body.indexOf('return;\n  }\n  location.hash') > body.indexOf('await deleteDoc('));
});
